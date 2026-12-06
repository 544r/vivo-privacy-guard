# vivo / iQOO 隐私守卫工具箱

**vivo 隐私守卫、系统更新暂停、i管家扫描守卫，整合为一个 KernelSU（KSU）Root APK。**

适用于 OriginOS 的相关管理需求。日常只用三个开关，切换后自动保存并应用；重新进入会读取手机的实际状态。

[下载 APK](https://github.com/544r/vivo-privacy-guard/releases/latest) · [版本记录](CHANGELOG.md) · [反馈问题](https://github.com/544r/vivo-privacy-guard/issues)

<img src="docs/images/home.png" alt="vivo 守卫工具箱：首页状态与隐私守卫、更新暂停、扫描守卫三个开关" width="360">

## 三个功能

| 功能 | 用途 |
| --- | --- |
| 隐私守卫 | 按选项限制统计、广告、诊断等上报，以及相关服务或应用联网。 |
| 更新暂停 | 暂停系统更新（OTA）和软件参数更新的相关检查。 |
| 扫描守卫 | 按选项关闭 i管家自动扫描、扫描页面和推送。 |

隐私和扫描的细项在各自的“选项”里；修复、运行详情、操作记录和停用入口在右上角菜单里。

## 安装和使用

需要 **KernelSU root、ARM64、Android 10 或以上版本，并在手机主用户中使用**。当前实现针对 vivo / iQOO 的系统组件，已在一台 V2324HA 设备上验证；其他机型和 OriginOS 版本尚未逐一验证。

1. 从 [Releases](https://github.com/544r/vivo-privacy-guard/releases/latest) 下载并安装 `.apk`，无需将它刷成模块。
2. 打开应用，点击“连接”，在 KernelSU 中允许 root 权限。
3. 点击“开始使用”，核对导入或默认的开关状态。
4. 打开需要的功能，等待首页显示应用结果。之后切换开关会自动保存，不需要另点保存按钮。

没有旧配置时，三个总开关默认关闭。开启隐私守卫前可以查看细项，其中“阻断云服务联网”会影响云同步；更新暂停需要更新系统时可自行关闭。

## 后台与卸载

APK 提供控制界面，维护进程在 root 层运行。已实测普通切后台后进程仍在、规则和组件检查通过；这不等于已验证系统强杀或所有设备的后台策略。

**卸载前请先在右上角选择“停用工具箱”，等待恢复完成，再卸载 APK。** 直接卸载 APK 不会自动撤销 root 层规则和开机脚本。

## 从旧模块迁移

支持识别以下三个旧模块的已知版本：

- `zz-vivo-privacy-guard`：vivo 隐私守卫
- `zz-vivo-update-pause`：vivo update pause
- `zz-iqoo-scan-guard`：i管家扫描守卫

开始使用时会导入已有开关并归档旧模块，保留恢复所需的数据。应用内可以选择“退回旧模块”。修改过的未知版本会拒绝自动接管，避免误处理。

扫描旧模块没有完整原始记录，关闭其限制时，对它明确禁用过的组件恢复为系统默认状态。旧更新模块历史修改无法反推，接管时保存当时的设置。

## 代理、效果与验证范围

应用不创建 VPN。后端管理自身的 `VG_PRIV`、`VG_UPD` 链；已在 AsteriskMeta / TPROXY 环境中核对无关规则未被改动。验证范围和限制见 [测试记录](docs/VALIDATION.md)。

域名拦截沿用旧模块的 TCP 字符串匹配，不能保证覆盖加密域名、QUIC 或分段的 TLS 握手。首页“运行正常”表示配置检查通过，不代表所有上报路径都已完成实测。

维护间隔随配置为 60 或 300 秒，失败时退避。这是检查周期；目前没有可靠的 CPU 秒/小时测量值。

## 源码与构建

- `app/`：Android 界面和 root 调用
- `backend/`：规则、组件、设置与迁移逻辑
- `native/`：独立维护进程
- `tests/`：隔离测试及旧模块迁移样本

详见 [构建与测试](docs/BUILDING.md)。仓库不包含发布签名私钥、手机调试记录或个人配置。

English: Root toolbox for vivo / iQOO devices with KernelSU: privacy controls, OTA update pause, and iManager scan controls.
