# Stash Flow

面向 Android 的非官方中文 Stash Server 客户端，使用 Flutter 构建，开发中使用了 AI 辅助。设备直连你配置的服务器，无中转、不收集遥测数据。

## 安装与连接

**[下载 v1.2.3 arm64-v8a APK](https://github.com/Sakurabluer/stash-app-flow/releases/download/v1.2.3/stash-flow-v1.2.3-arm64-v8a.apk)** · **[下载 v1.2.3 armeabi-v7a APK](https://github.com/Sakurabluer/stash-app-flow/releases/download/v1.2.3/stash-flow-v1.2.3-armeabi-v7a.apk)** · [SHA-256 校验文件](https://github.com/Sakurabluer/stash-app-flow/releases/download/v1.2.3/stash-flow-v1.2.3-SHA256SUMS.txt) · [发布页](https://github.com/Sakurabluer/stash-app-flow/releases/tag/v1.2.3) · [更新记录](CHANGELOG.md)

- 需要 Android 8.0 及以上，按设备架构选择 `arm64-v8a` 或 `armeabi-v7a` 安装包。旧正式版可按相同架构覆盖升级，保留连接与收藏。
- 首次打开时填写自己的 Stash Server 地址和 API Key。支持切换服务器，密钥和本地收藏按服务器隔离。

## 使用

- **首页和媒体库**：查看最近添加、随机发现和最近未看完的视频。点右上角搜索标题或文件名；媒体库支持筛选（未观看 / 4K / 长片，由服务器筛选并返回准确总数）和服务端排序。
- **全部**：按目录或标签浏览。目录内点“全部视频”或“全部图片”可汇总所有子目录，按文件名或添加时间排序。图片支持缩放和跨页查看。
- **收藏**：收藏的场景详情按每批 30 项从服务器分批加载，滚动到底部或点击“加载更多”继续加载全部收藏，单批失败可重试。
- **发现新文件**：刷新只重读已入库内容。要让服务器检查新文件，在“全部”的更多菜单选“扫描媒体库”，或进入目标目录选“扫描此目录”。扫描完成后自动刷新。
- **播放**：可切换服务器提供的原始流和转码流，支持横竖屏、缩放、前后跳转 10 秒和长按右侧临时 2 倍速。

## 当前限制

搜索支持分页加载。“最近未看完”按最近播放时间从全库查询，排除进度为 0 和已看完的视频。目录汇总不自动连播，客户端不提供定时扫描。

## 开发与反馈

反馈问题时请隐去密钥、服务器地址和私人媒体信息。参见[隐私说明](PRIVACY.md)和[漏洞报告方式](SECURITY.md)。

本项目与 Stash 及其维护者无隶属、授权或背书关系，不提供账号，不托管或分发媒体。请仅访问有权使用的内容并遵守当地法律。源码采用 [MIT 许可证](LICENSE)，第三方组件适用[各自的许可证](THIRD_PARTY_NOTICES.md)。
