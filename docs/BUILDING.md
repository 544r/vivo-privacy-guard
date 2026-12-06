# 构建与测试

当前 APK 构建脚本适用于 Windows，不使用 Gradle。需要 Python 3、JDK 17，以及 Android SDK 中的以下版本：

- platform：`android-36`
- build-tools：`36.0.0`
- NDK：`27.2.12479018`

安装依赖后，在仓库根目录的 PowerShell 中运行：

```powershell
# 按实际安装位置设置；JAVA_HOME 指向 JDK 根目录。
$env:JAVA_HOME = 'C:\Program Files\Eclipse Adoptium\jdk-17.0.20.8-hotspot'
$env:ANDROID_SDK_ROOT = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
py -3 build.py
py -3 tests/test_ui_state.py
py -3 tests/check_artifact.py
```

构建产物位于 `dist/`。首次构建会生成自己的签名文件并放入 `signing/`；后续构建沿用它。请保留自己的密钥，不要提交到仓库。自行生成的签名不能直接覆盖发布者签名的同包名 APK。

`backend/legacy-hashes.txt` 和 `tests/fixtures/legacy/` 已随源码提供。迁移样本需要保持原始字节，因此 `.gitattributes` 禁止对这些文件进行换行转换。

后端与进程测试需要 Linux 或 WSL 中的 Python 3、C 编译器、POSIX shell：

```sh
sh tests/run.sh
```

这些测试使用临时目录和模拟命令，不连接手机。进程测试以 `VG_TEST` 编译测试版本，不执行真实 Android 后端。

构建成功、离线测试通过和手机实测是不同验证范围。重新构建会重置构建清单中的手机验证状态，不应把旧设备记录当作新产物的实测结果。
