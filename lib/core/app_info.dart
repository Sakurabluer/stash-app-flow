/// 应用版本信息；与 pubspec.yaml 的 version 保持一致（有测试校验）。
const appVersion = '1.2.3';
const appBuildNumber = '5011';
const appVersionLabel = '$appVersion+$appBuildNumber';

/// 内置隐私说明摘要，内容与仓库 PRIVACY.md 保持一致，避免运行时读取外部文件。
const appPrivacySummary = '''
Stash Flow 不运营后端服务，不收集分析、遥测、广告标识、联系人、位置或媒体文件。

应用直接从你的设备连接你配置的 Stash Server 地址。服务器地址、本地收藏、目录偏好和待处理扫描任务信息（含所选目录路径）保存在应用私有偏好中；API Key 保存在 Android 安全存储中，仅在需要 API 或媒体请求时发送到已配置的 Stash Server。

应用不会把你的 Stash 数据上传给项目维护者。所配置 Stash Server 的隐私与安全由该服务器的运营者负责。

卸载应用或清除应用数据会删除本地保存的服务器配置与收藏。请勿在公开问题反馈中包含 API Key、私人服务器地址或个人媒体信息。''';
