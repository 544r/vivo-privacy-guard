package cn.local.vivoguard;

import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** An edit remains a request until the backend has been read again. */
final class GuardState {
    static final List<String> KEYS = Collections.unmodifiableList(Arrays.asList(
        "MASTER_ENABLE", "ENABLE_STSDK", "ENABLE_VCODE", "ENABLE_AD",
        "ENABLE_INSTALL_STATS", "ENABLE_DIAGNOSTIC", "ENABLE_APPSTORE_FILING",
        "ENABLE_FRAUD", "ENABLE_TELESAFE", "ENABLE_360", "ENABLE_UID_CLOUD",
        "ENABLE_UID_LOGSYSTEM", "FORCE_WITH_PROXY", "DISABLE_IQOO_FRAUD",
        "DISABLE_PHONE_FRAUD", "DISABLE_WORD_DETECT", "UPDATE_PAUSE", "SCAN_ENABLE",
        "DISABLE_SCAN", "DISABLE_SCAN_UI", "DISABLE_PUSH"));
    final Map<String,String> status;
    private final Map<String,Boolean> config;
    private GuardState(Map<String,String> status, Map<String,Boolean> config) {
        this.status = Collections.unmodifiableMap(new LinkedHashMap<>(status));
        this.config = Collections.unmodifiableMap(new LinkedHashMap<>(config));
    }
    static GuardState read(Map<String,String> values) {
        if (!"0".equals(values.get("ACTIVE")) && !"1".equals(values.get("ACTIVE")))
            throw new IllegalArgumentException("没有读到完整的运行状态");
        Map<String,Boolean> config = new LinkedHashMap<>();
        for (String key : KEYS) {
            String value = values.get(key);
            if (!"0".equals(value) && !"1".equals(value))
                throw new IllegalArgumentException("没有读到完整设置：" + key);
            config.put(key, "1".equals(value));
        }
        return new GuardState(values, config);
    }
    boolean active() { return "1".equals(status.get("ACTIVE")); }
    boolean enabled(String key) { return Boolean.TRUE.equals(config.get(key)); }
    boolean needsDaemon() {
        // Older backends still require their original all-function loop.
        return !"on-demand".equals(status.get("MAINTENANCE")) || enabled("UPDATE_PAUSE");
    }
    boolean healthy() {
        return active() && "ok".equals(status.get("CHECK"))
            && (!needsDaemon() || "running".equals(status.get("DAEMON")))
            && "installed".equals(status.get("BOOT"));
    }
    boolean allOff() { return !enabled("MASTER_ENABLE") && !enabled("UPDATE_PAUSE") && !enabled("SCAN_ENABLE"); }
    boolean hasLegacy() {
        for (String key : status.keySet()) if (key.startsWith("LEGACY_")) return true;
        return false;
    }
    Map<String,Boolean> selection() { return new LinkedHashMap<>(config); }
    Map<String,Boolean> change(String key, boolean value) {
        if (!config.containsKey(key)) throw new IllegalArgumentException("未知开关");
        Map<String,Boolean> request = selection(); request.put(key, value); return request;
    }
}
