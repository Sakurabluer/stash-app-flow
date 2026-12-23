# Flutter 开发与测试

使用 [.fvmrc](.fvmrc) 指定的 Flutter 3.44.8（Dart 3.12.2）、JDK 17 和 Android SDK，最低运行版本为 API 26。依赖以 [pubspec.yaml](pubspec.yaml) 和 `pubspec.lock` 为准。新机器先看[源码恢复](SOURCE_BACKUP_GUIDE.md)。

## 常用命令

在项目根目录执行。使用 FVM 时将 `flutter` 换成 `fvm flutter`。

```sh
flutter pub get
flutter run
```

修改代码后先跑相关用例和测试文件，再做静态分析和全量测试。以扫描为例：

```sh
flutter test test/scan_controller_test.dart --plain-name 'late submission response stays with its original server'
flutter test test/scan_controller_test.dart
flutter analyze
flutter test
flutter build apk --debug
```

涉及原生配置、插件或打包时构建 debug APK。播放、手势、旋转和覆盖升级需单独记录设备验证结果。正式构建见[签名与发布](SIGNING.md)。

## 异常场景回归

[健壮性评估](ROBUSTNESS_REPORT.md)中的临时用例不是仓库测试。修复前先在 `test/` 中写能稳定复现的用例，断言**正确行为**，确认在旧实现上因目标问题失败。修复后依次跑相关用例、静态分析和全量测试，记录实际命令及结果。不能把“成功观察到错误”算成修复通过。

| 场景 | 测试方式与验收要求 |
|---|---|
| 请求乱序 | 用 `ProviderContainer` 覆盖客户端，以 `Completer` 控制旧请求晚于新请求完成。覆盖成功和异常两条路径；切服、换排序、刷新、销毁后，旧操作不得写入新状态或重置其加载标记。取消请求不能代替代次校验。 |
| 持久化 | 用模拟存储预置非空收藏和多台服务器。覆盖读取中操作、读取失败、保存失败、快速连点、并发切换和删除；核对内存、重新读取及重建容器后的状态。不可把加载中或错误当成空数据保存。 |
| 分页与搜索 | 第 2 页失败后重试，断言第 1 页、滚动位置及页码不丢失，重试不重复。使用 Widget 虚拟时间跨过防抖间隔，验证清空后没有新查询。 |
| 扫描与刷新 | 模拟状态查询失败、队列为空、迟到回执、任务终态和追加刷新失败。分别统计查询、扫描提交、刷新次数。对照[专项验收](DIRECTORY_MEDIA_PLAN.md#优化待办)，不得因状态未知自动重提。 |
| 播放器 | 模拟平台初始化、运行中错误及延迟切流；退出后不得向候选控制器发出播放指令，控制器各释放一次。设备另测音频、转码定位、手势和方向恢复。 |
| 布局与性能 | 覆盖窄屏、880 × 412 横屏和 1.5 倍字体，检查溢出及按钮可用性。排序基准记录样本分布、运行环境和预热方式；Android 帧耗时另用设备测量。 |

测试仅使用脱敏样本、模拟客户端或本机回环服务。涉及存储键变更时，另测旧记录迁移、迁移中断后再次启动和不同服务器隔离。

## 代码入口与约束

- **导航**：`lib/main.dart` 以 `ProviderScope` 启动 `StashApp`。`lib/app/app.dart` 根据 `serverSessionProvider` 重定向并监听 `scanProvider`。`StatefulShellRoute.indexedStack` 和 `AppShell` 顺序一致：首页、媒体库、收藏、全部、设置。目录和汇总属于“全部”；搜索、详情和播放器独立于底栏。
- **数据**：`activeServerSessionProvider` 驱动 `lib/shared/providers.dart` 的 `stashApiProvider`。由 `lib/core/network/stash_api_client.dart` 通过 Dio 请求 `/graphql`，模型放在 `lib/shared/models/`。Widget 不拼查询、媒体地址或认证头。
- **会话**：`lib/core/server/server_session.dart` 从规范化 URL 派生稳定 ID。API Key 按服务器存入 `FlutterSecureStorage`；服务器元数据、收藏、目录快照与偏好、扫描任务使用 `SharedPreferences`。改 ID 或存储键须兼容旧数据。切服后旧请求不能覆盖新状态。
- **网络与界面**：认证头仅发往配置的服务器，重定向也要校验目标，不关闭 TLS 校验。日志和测试样本须脱敏。区分加载、空数据和失败；分页失败保留已有内容并提供重试。
- **目录与扫描**：索引、路径范围和任务恢复遵守[目录与扫描规则](DIRECTORY_MEDIA_PLAN.md)。
- **播放**：`scene_stream.dart` 清理媒体 URL 并构造服务端起播流。`lib/features/player/` 使用 `video_player`，`PlayerTimeline` 将流内位置与起播偏移相加。切流或拖动时区分原始流、转码流和分段流，偏移只算一次；退出时释放控制器、监听和计时器，恢复方向与系统界面。
