# 源码备份与恢复

## 备份

保留版本库中的源码、测试、Android 工程（含 Gradle Wrapper）、`pubspec.yaml`、`pubspec.lock`、`.fvmrc`、`.metadata` 和分析配置。不要打包 SDK、缓存、构建产物、IDE 配置或含本机路径的 `android/local.properties`。

源码备份不包含手机上的连接、收藏或播放状态。服务器地址和 API Key 不写进源码；发布密钥与密码按[签名说明](SIGNING.md)单独保管。

## 新机器恢复

1. 安装[开发环境](FLUTTER_DEVELOPMENT_GUIDE.md)及 Android Studio。Android SDK 需包含 Platform Tools、Build Tools 和 API 36 平台。
2. 在含 `pubspec.yaml` 的目录运行 `flutter doctor`，修复 Android 工具链问题。需要接受许可时运行 `flutter doctor --android-licenses`。
3. 按[常用命令](FLUTTER_DEVELOPMENT_GUIDE.md#常用命令)恢复依赖、静态分析、运行测试并构建 debug APK。依赖异常时重建 `.dart_tool/`；SDK 路径错误时检查 `android/local.properties` 是否沿用了旧机器路径。

## 安装调试包

确认设备和安装授权后执行：

```sh
adb devices
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

`-r` 仅在包名、签名和版本兼容时才能保留数据覆盖安装。debug 包不能覆盖原签名正式版。安装冲突时先核对包名、证书和 `versionCode`，不要直接卸载或清除数据，否则本地连接与收藏会丢失。
