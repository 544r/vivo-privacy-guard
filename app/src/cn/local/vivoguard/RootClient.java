package cn.local.vivoguard;

import android.content.Context;
import android.os.Build;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.TimeUnit;

final class RootClient {
    static final String BASE = "/data/adb/vivo_guard_toolbox";
    private final Context context;
    RootClient(Context context) { this.context = context.getApplicationContext(); }
    static String quote(String s) { return "'" + s.replace("'", "'\\''") + "'"; }
    static final class Result {
        final int code; final String text;
        Result(int code, String text) { this.code = code; this.text = text; }
        String require() throws IOException {
            if (code != 0) throw new IOException("操作没有完成（" + code + "）\n" + text);
            return text;
        }
    }
    Result run(String command) throws Exception {
        Process p = new ProcessBuilder("su", "-c", command).redirectErrorStream(true).start();
        p.getOutputStream().close();
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        Thread reader = new Thread(() -> {
            try (InputStream in = p.getInputStream()) {
                byte[] buf = new byte[4096]; int count;
                while ((count = in.read(buf)) != -1) {
                    synchronized (output) {
                        if (output.size() < 131072) output.write(buf, 0, Math.min(count, 131072 - output.size()));
                    }
                }
            } catch (IOException ignored) {}
        }, "root-output");
        reader.setDaemon(true); reader.start();
        if (!p.waitFor(210, TimeUnit.SECONDS)) {
            p.destroy(); reader.join(1000);
            throw new IOException("root 操作超时，状态可能已部分改变。请刷新实际状态后再决定是否重试。");
        }
        reader.join(2000);
        synchronized (output) { return new Result(p.exitValue(), new String(output.toByteArray(), StandardCharsets.UTF_8)); }
    }
    private File copyAsset(String name) throws IOException {
        File dir = new File(context.getFilesDir(), "payload");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("不能创建应用文件目录");
        File dest = new File(dir, name);
        try (InputStream in = context.getAssets().open("backend/" + name); OutputStream out = new FileOutputStream(dest)) {
            byte[] buf = new byte[8192]; int n; while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
        }
        return dest;
    }
    void connect() throws Exception {
        boolean arm64 = false;
        for (String abi : Build.SUPPORTED_ABIS) if (abi.equals("arm64-v8a")) arm64 = true;
        if (!arm64) throw new IOException("本测试版仅支持 ARM64 设备");
        if (android.os.Process.myUid() / 100000 != 0) throw new IOException("请在手机主用户中安装使用，暂不接管分身用户");
        String[] names = {"guardd", "backend.sh", "lib.sh", "migration.sh", "boot.sh", "install.sh", "default.conf", "legacy-hashes.txt", "payload.sha256"};
        Map<String,File> files = new LinkedHashMap<>();
        for (String name : names) files.put(name, copyAsset(name));
        File digest = files.get("payload.sha256");
        StringBuilder cmd = new StringBuilder("set -e\numask 077\n[ \"$(id -u)\" = 0 ] || exit 77\n");
        cmd.append("[ -d /data/adb/ksu ] || { echo '当前版本需要 KernelSU 开机环境'; exit 78; }\n");
        cmd.append("[ ! -L ").append(BASE).append(" ] || exit 77\n");
        cmd.append("if [ -e ").append(BASE).append(" ]; then [ -f ").append(BASE).append("/install.marker ] || { echo '后端路径存在未知数据，拒绝覆盖'; exit 77; }; fi\n");
        cmd.append("mkdir -p ").append(BASE).append("\nchmod 700 ").append(BASE).append("\n");
        cmd.append("if [ -f ").append(BASE).append("/payload.sha256 ] && cmp -s ").append(quote(digest.getAbsolutePath())).append(' ').append(BASE).append("/payload.sha256; then exit 0; fi\n");
        cmd.append("echo 1 > ").append(BASE).append("/install.marker\n");
        String stage = BASE + "/update-" + UUID.randomUUID().toString().replace("-", "");
        cmd.append("mkdir ").append(stage).append("\nchmod 700 ").append(stage).append('\n');
        for (Map.Entry<String,File> entry : files.entrySet()) {
            String target = stage + "/" + entry.getKey();
            cmd.append("cp ").append(quote(entry.getValue().getAbsolutePath())).append(' ').append(target).append('\n');
            cmd.append("chmod ").append(entry.getKey().equals("guardd") ? "700 " : "600 ").append(target).append('\n');
        }
        // The staged native binary supplies the same lock as normal operations.
        cmd.append(stage).append("/guardd install ").append(stage).append('\n');
        for(String name : names)cmd.append("rm -f ").append(stage).append('/').append(name).append('\n');
        cmd.append("rm -f ").append(stage).append("/backup/*\nrmdir ").append(stage).append("/backup ").append(stage).append('\n');
        run(cmd.toString()).require();
    }
    String action(String name) throws Exception {
        if (!Arrays.asList("status", "preview", "repair", "deactivate", "rollback", "log").contains(name)) throw new IOException("不支持的动作");
        String prefix = Arrays.asList("repair", "deactivate", "rollback").contains(name) ? "ui " : "";
        return run(BASE + "/guardd exec " + prefix + name).require();
    }
    String apply(Map<String,Boolean> values) throws Exception {
        String id = UUID.randomUUID().toString().replace("-", "");
        File request = new File(context.getFilesDir(), "request-" + id + ".conf");
        try (Writer writer = new OutputStreamWriter(new FileOutputStream(request), StandardCharsets.UTF_8)) {
            for (Map.Entry<String,Boolean> entry : values.entrySet()) {
                if (!entry.getKey().matches("[A-Z][A-Z0-9_]*")) throw new IOException("无效配置键");
                writer.write(entry.getKey() + "=" + (entry.getValue() ? "1" : "0") + "\n");
            }
        }
        String target = BASE + "/" + request.getName();
        try {
            return run("set -e\numask 077\ncp " + quote(request.getAbsolutePath()) + " " + target + ".next\nchmod 600 " + target + ".next\nmv -f " + target + ".next " + target + "\n" + BASE + "/guardd exec ui apply " + target).require();
        } finally { request.delete(); }
    }
    static Map<String,String> parse(String text) {
        Map<String,String> map = new LinkedHashMap<>();
        for (String line : text.split("\n")) {
            int p = line.indexOf('=');
            if (p > 0 && line.substring(0,p).matches("[A-Za-z0-9_-]+")) map.put(line.substring(0,p), line.substring(p+1).trim());
        }
        return map;
    }
}
