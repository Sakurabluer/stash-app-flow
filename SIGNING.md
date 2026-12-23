# Android 签名与发布

开发、测试和 debug 构建不需要正式密钥。仅在明确要求发布时执行以下流程。

## 签名配置

[Gradle](android/app/build.gradle.kts) 从环境读取 `STASH_FLOW_KEYSTORE`（密钥库路径）、`STASH_FLOW_KEY_ALIAS`、`STASH_FLOW_STORE_PASSWORD` 和 `STASH_FLOW_KEY_PASSWORD`。四项都非空才配置 release 签名。

密钥库保存在仓库外并离线备份，配置值使用可信密码管理器保存。只检查是否已配置，不打印值，不提交、不放进源码包或发布附件，也不通过 Issue 或聊天发送。丢失密钥或密码将无法覆盖升级原安装。

## 发布检查

1. 更新 `pubspec.yaml` 的 `version: 版本号+构建号`。构建号须高于已分发的正式版和测试版。需覆盖正式版的测试包也须沿用原签名；独立签名的发行版应使用不同应用 ID。
2. 完成[开发验证](FLUTTER_DEVELOPMENT_GUIDE.md)，构建 ARM64 包并核对产物：

```sh
flutter build apk --release --target-platform=android-arm64
apk=build/app/outputs/flutter-apk/app-release.apk
aapt dump badging "$apk"
apksigner verify --print-certs "$apk"
```

3. 确认应用 ID 为 `io.github.sakurabluer.stashflow`、版本正确、仅含 `arm64-v8a`，且签名验证通过、证书 SHA-256 与下方一致。不符合时不得作为正式包分发。

```text
3A:54:3B:54:FA:D6:B0:24:2F:AB:8E:E6:51:1B:F1:F7:3B:2C:AF:6B:4E:25:EF:1C:12:17:C3:B8:04:DB:AE:58
```

4. 验证覆盖安装和数据保留。按最终文件名生成 APK 的 SHA-256 校验文件（不是证书指纹），经授权发布到 GitHub Release，同步 [README](README.md) 下载链接和[中文更新记录](CHANGELOG.md)。
