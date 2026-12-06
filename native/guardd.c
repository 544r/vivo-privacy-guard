#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifdef VG_TEST
#define SH "/bin/sh"
#define TIMEOUT 5
static const char *base;
#else
#define SH "/system/bin/sh"
#define TIMEOUT 180
static const char *base = "/data/adb/vivo_guard_toolbox";
#endif
static volatile sig_atomic_t stopping, waking;
static char executable[PATH_MAX];
static void on_signal(int sig) { if (sig == SIGUSR1) waking = 1; else stopping = 1; }
static void path(char *buf, const char *name) { snprintf(buf, PATH_MAX, "%s/%s", base, name); }
static int open_lock(const char *name) {
    char buf[PATH_MAX]; path(buf, name);
    return open(buf, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
}
static long long mono(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec; }
static int execute_script(const char *script, int argc, char **argv, bool waitlock) {
    int fd = open_lock("operation.lock");
    if (fd < 0) return 71;
    long long until = mono() + (waitlock ? 15 : 0);
    while (flock(fd, LOCK_EX | LOCK_NB)) {
        if (errno != EWOULDBLOCK || mono() >= until || stopping) { close(fd); return 75; }
        usleep(100000);
    }
    char **args = calloc((size_t)argc + 3, sizeof(char *));
    if (!args) { close(fd); return 71; }
    args[0] = SH; args[1] = (char *)script;
    for (int i = 0; i < argc; i++) args[i + 2] = argv[i];
    pid_t child = fork();
    if (child == 0) {
        setpgid(0, 0); close(fd);
        signal(SIGTERM, SIG_DFL); signal(SIGINT, SIG_DFL); signal(SIGUSR1, SIG_DFL);
        execv(SH, args); _exit(127);
    }
    free(args);
    if (child < 0) { close(fd); return 71; }
    setpgid(child, child);
    int status = 0, result = 124;
    until = mono() + TIMEOUT;
    for (;;) {
        pid_t r = waitpid(child, &status, WNOHANG);
        if (r == child) { result = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status); break; }
        if (r < 0 && errno != EINTR) { result = 71; break; }
        if (stopping || mono() >= until) {
            kill(-child, SIGTERM); usleep(300000); kill(-child, SIGKILL);
            while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
            break;
        }
        usleep(100000);
    }
    close(fd); return result;
}
static int execute(int argc, char **argv, bool waitlock) {
    char script[PATH_MAX]; path(script, "backend.sh");
    return execute_script(script, argc, argv, waitlock);
}
static pid_t daemon_pid(void) {
    int fd = open_lock("daemon.lock");
    if (fd < 0) return 0;
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) { close(fd); return 0; }
    close(fd);
    char file[PATH_MAX], target[PATH_MAX], proc[64]; path(file, "daemon.pid");
    FILE *f = fopen(file, "r"); long value = 0;
    if (f) { if (fscanf(f, "%ld", &value) != 1) value = 0; fclose(f); }
    if (value <= 1 || value > INT_MAX) return 0;
    snprintf(proc, sizeof(proc), "/proc/%ld/exe", value);
    ssize_t n = readlink(proc, target, sizeof(target)-1);
    if (n < 0) return 0;
    target[n] = 0;
    if (strcmp(target, executable) || kill((pid_t)value, 0)) return 0;
    return (pid_t)value;
}
static int interval(void) {
    char buf[PATH_MAX], line[96]; path(buf, "active");
    if (access(buf, F_OK)) return 0;
    path(buf, "config.conf");
    FILE *f = fopen(buf, "r"); int seconds = 0;
    if (f) { while (fgets(line, sizeof(line), f)) if (!strcmp(line, "UPDATE_PAUSE=1\n")) seconds = 60; fclose(f); }
#ifdef VG_TEST
    if (seconds && getenv("VG_TEST_INTERVAL")) seconds = 2;
#endif
    return seconds;
}
static int run_daemon(int notify_fd) {
    int fd = open_lock("daemon.lock");
    if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB)) {
        if (notify_fd >= 0) { (void)!write(notify_fd, "0", 1); close(notify_fd); }
        if (fd >= 0) close(fd);
        return 0;
    }
    char buf[PATH_MAX]; path(buf, "daemon.pid");
    FILE *f = fopen(buf, "w");
    if (!f) { close(fd); return 71; }
    fprintf(f, "%ld\n", (long)getpid()); fclose(f);
    if (notify_fd >= 0) { (void)!write(notify_fd, "1", 1); close(notify_fd); }
    int failures = 0, result = 0;
    // Explicit apply/boot already performs a full transaction. Wait before
    // the first periodic pass; only mutable updater settings need polling.
    while (!stopping) {
        int seconds = interval();
        if (!seconds) break;
        if (result == 75) seconds = 3;
        if (failures) { int shift = failures > 5 ? 5 : failures; seconds *= 1 << shift; if (seconds > 1800) seconds = 1800; }
        long long next = mono() + seconds;
        sigset_t signals, oldmask;
        sigemptyset(&signals);
        sigaddset(&signals, SIGTERM); sigaddset(&signals, SIGINT); sigaddset(&signals, SIGUSR1);
        sigprocmask(SIG_BLOCK, &signals, &oldmask);
        while (!stopping && !waking) {
            long long remaining = next - mono();
            if (remaining <= 0) break;
            struct timespec timeout = { .tv_sec = (time_t)remaining, .tv_nsec = 0 };
            int sig = sigtimedwait(&signals, NULL, &timeout);
            if (sig > 0) on_signal(sig);
        }
        sigprocmask(SIG_SETMASK, &oldmask, NULL);
        if (stopping || !interval()) break;
        waking = 0;
        char *arg[] = {"update-tick"};
        result = execute(1, arg, false);
        if (result && result != 75) failures++; else if (!result) failures = 0;
    }
    path(buf, "daemon.pid"); unlink(buf); close(fd); return 0;
}
static int start_daemon(void) {
    if (!interval()) return 0;
    if (daemon_pid()) return 0;
    int p[2]; if (pipe2(p, O_CLOEXEC)) return 71;
    pid_t c = fork();
    if (c < 0) { close(p[0]); close(p[1]); return 71; }
    if (c == 0) {
        close(p[0]); if (setsid() < 0) _exit(71);
        pid_t grand = fork(); if (grand < 0) _exit(71); if (grand > 0) _exit(0);
        int nullfd = open("/dev/null", O_RDWR);
        if (nullfd < 0) _exit(71);
        dup2(nullfd, 0); dup2(nullfd, 1); dup2(nullfd, 2); if (nullfd > 2) close(nullfd);
        chdir("/"); _exit(run_daemon(p[1]));
    }
    close(p[1]); int status; while (waitpid(c, &status, 0) < 0 && errno == EINTR) {}
    char b = 0; ssize_t n = read(p[0], &b, 1); close(p[0]);
    return n == 1 && (b == '1' || b == '0') ? 0 : 71;
}
static int stop_daemon(void) {
    pid_t p = daemon_pid(); if (!p) return 0;
    if (kill(p, SIGTERM)) return 71;
    for (int i = 0; i < 60; i++) { if (!daemon_pid()) return 0; usleep(100000); }
    return 75;
}
static int install_payload(const char *stage) {
    // The APK stages only its own payload in a private root-owned directory.
    // Reuse the operation lock so upgrades cannot overlap apply/restore.
    char prefix[PATH_MAX], script[PATH_MAX]; struct stat st;
    path(prefix, "update-"); size_t n = strlen(prefix);
    if (strncmp(stage, prefix, n) || strlen(stage + n) != 32) return 64;
    for (const char *p = stage + n; *p; p++)
        if (!((*p >= '0' && *p <= '9') || (*p >= 'a' && *p <= 'f'))) return 64;
    if (lstat(stage, &st) || !S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & 0077)) return 77;
    if (snprintf(script, sizeof(script), "%s/install.sh", stage) >= (int)sizeof(script)) return 64;
    if (lstat(script, &st) || !S_ISREG(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & 0077)) return 77;
    char *args[] = {(char *)stage};
    return execute_script(script, 1, args, true);
}
int main(int argc, char **argv) {
#ifdef VG_TEST
    base = getenv("VG_TEST_BASE"); if (!base || base[0] != '/') return 64;
#else
    if (geteuid() != 0) { fputs("需要 root 权限\n", stderr); return 77; }
    setenv("PATH", "/system/bin:/system/xbin:/vendor/bin", 1);
#endif
    umask(0077);
    struct stat st;
    if (lstat(base, &st) || !S_ISDIR(st.st_mode) || S_ISLNK(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & 0022)) return 77;
    ssize_t n = readlink("/proc/self/exe", executable, sizeof(executable)-1);
    if (n < 0) return 71;
    executable[n] = 0;
    signal(SIGTERM, on_signal); signal(SIGINT, on_signal); signal(SIGHUP, SIG_IGN); signal(SIGUSR1, on_signal);
    if (argc < 2) return 64;
    if (!strcmp(argv[1], "start")) return start_daemon();
    if (!strcmp(argv[1], "status")) { pid_t p = daemon_pid(); printf("DAEMON=%s\nPID=%ld\n", p ? "running" : "stopped", (long)p); return 0; }
    if (!strcmp(argv[1], "wake")) { pid_t p = daemon_pid(); if (p) kill(p, SIGUSR1); return 0; }
    if (!strcmp(argv[1], "stop")) return stop_daemon();
    if (!strcmp(argv[1], "sync")) return interval() ? start_daemon() : stop_daemon();
    if (!strcmp(argv[1], "install") && argc == 3) return install_payload(argv[2]);
    if (!strcmp(argv[1], "exec") && argc >= 3) return execute(argc-2, argv+2, true);
    return 64;
}
