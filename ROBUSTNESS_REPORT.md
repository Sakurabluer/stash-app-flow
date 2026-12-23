# Stash Flow 健壮性评估

评估日期：2026-12-23 · 版本：`1.2.0+5008` · 源码基准：`19b3d4b` · 环境：WSL2、Flutter 3.44.8、Dart 3.12.2

**建议先修复收藏、切服和扫描恢复，再扩展播放队列等功能。** 现有测试覆盖了目录路径、隐藏与去重、部分扫描流程、导航、播放时间轴和手势变换。但它们全部通过时，仍可通过改变异步操作的完成顺序，复现收藏丢失和旧服务器数据覆盖新列表等问题。暂不建议整体重写或直接更换存储方案。

本报告记录检查时的行为，不是修复或发布记录。实施顺序见[后续计划](FEATURE_PLAN.md)，目录和扫描验收见[专项规则](DIRECTORY_MEDIA_PLAN.md#优化待办)，通用回归要求见[开发指南](FLUTTER_DEVELOPMENT_GUIDE.md#异常场景回归)。

## 如何跟踪

- **P1**：数据丢失、跨服务器状态错乱、任务范围或重复提交风险。**P2**：功能中断、错误恢复、明显卡顿或显示错误。**P3**：体验和维护成本。
- 🔴 已复现，待修复（控制器、模拟平台或 Widget，不等于真机复现）；🟠 静态确认代码路径，触发条件或实际影响待验证；🟡 性能优化，待处理；🔵 已修复，待回归；🟢 已验证通过。
- 后续按编号更新状态，保留原始复现证据。标记通过时补充修复版本、正式回归用例和结果；需要设备验证的项目另记设备与场景。尚未验证的部分不能据此标为通过。

## P1 数据与任务一致性

| 编号与状态 | 触发条件与观察结果 | 修复与验收要点 |
|---|---|---|
| P1-01 🔵 [收藏写入](lib/shared/providers.dart#L194-L216) | 模拟存储预存 `[1, 2]`，读取完成前调用 `toggle('3')`，重新加载后只剩 `[3]`。真实点击命中该时序的频率未知。 | 读取成功前禁用或排队，读取失败不得按空集写入。按服务器串行保存，失败时提示并恢复上次成功状态。重启后原两项仍在。 |
| P1-02 🔵 [媒体库翻页](lib/shared/providers.dart#L128-L186) | 延迟 A 的第 2 页，先切到 B 并加载成功，再放行 A。成功响应把 B 覆盖成 A 的两页，失败响应把 B 变成错误页。同一服务器换排序也会回退。 | 切服、换排序和刷新时更新请求代次；成功、失败和收尾均校验。新列表、排序、总数、页码和加载状态不被旧请求改变。 |
| P1-03 🔵 [服务器增删与切换](lib/core/server/server_session.dart#L155-L204) | 回环模拟接口延迟切换 B，期间删除 C。持久化列表先是 `[A, B]`，切换完成后又变成 `[A, B, C]`。 | 控制器串行处理冲突操作，基于最新列表保存；[设置页](lib/features/settings/settings_screen.dart#L91-L103)同步禁用冲突操作。重启后当前服务器与列表一致。 |
| P1-04 🔵 [恢复任务首次断网](lib/features/scanning/scan_provider.dart#L147-L204) | 预存任务 ID，首次查询失败后 `blocked == false`。推进 5 秒仍只查询 1 次；另一次测试中，用户再次发起扫描且模拟队列为空时新增了 1 次提交。不是自动重提。 | 未确认时保留任务、阻止重提并继续前台查询；恢复网络后跟踪至完成，新增提交为 0。 |
| P1-05 🔵 [恢复后重新扫描](lib/features/scanning/scan_widgets.dart#L186-L194) | 恢复失败任务时只剩 ID，点击“重新扫描”弹出“扫描媒体库”，而不是原目录。测试止于确认框，没有提交。 | 区分全库、指定目录和未知范围；旧记录无法确认范围时要求重新选择。提交前重新校验服务器配置。 |

## P2 播放、刷新与交互

| 编号与状态 | 触发条件与观察结果 | 修复与验收要点 |
|---|---|---|
| P2-01 🔵 [播放中断](lib/features/player/player_screen.dart#L288-L290) | 单一播放方式初始化成功后模拟平台报错，视频退回封面，没有失败说明和重试入口。 | 监听运行时 `hasError`，保留有效位置，提供重试或切流。验证恢复后能继续播放。 |
| P2-02 🔵 [切流时退出](lib/features/player/player_screen.dart#L235-L262) | 模拟新流初始化延迟，退出页面后才完成初始化。平台记录到旧控制器释放后，新控制器仍先 `play()` 再 `dispose()`。是否有残留声音未验证。 | 跟踪候选控制器，播放前校验页面及操作有效性。退出后新流播放次数为 0，新旧控制器各释放一次。 |
| P2-03 🔵 [系统方向恢复](lib/features/player/player_screen.dart#L516-L525) | 启动时未固定竖屏，退出播放器却指定 `portraitUp`，可能使普通页面不再自动旋转。 | 恢复应用原方向策略；设备验证横屏进入、返回及再次旋转。 |
| P2-04 🔵 [转码时间轴](lib/features/player/player_timeline.dart#L4-L24) | 若无场景时长且流只报告剩余时长，120 秒视频从 80 秒起播、剩余 40 秒时，位置可能被截到 40 秒。 | 分别模拟完整时长、剩余时长和未知时长；保留已知完整时长，偏移只算一次。不能对所有流无条件加偏移。 |
| P2-05 🔵 [追加目录刷新](lib/features/directories/directory_providers.dart#L101-L109) | 已有快照时阻塞第二轮拉取，调用扫描完成刷新，只让第三轮失败。目录报 `offline`，旧快照仍在，但扫描的 `refreshError` 为空。 | 等扫描后那一轮刷新结束再报告结果；失败只重试刷新。 |
| P2-06 🔵 [完成事件重复处理](lib/features/scanning/scan_provider.dart#L180-L188) | 模拟服务器保留同一 `FINISHED` 任务。两次冷启动各调用一次刷新入口，任务 ID 仍在。重复的是刷新，不是扫描。 | 成功处理后清除待恢复记录或标记已处理；刷新失败保留重试入口。 |
| P2-07 🟠 [扫描与目录边界](DIRECTORY_MEDIA_PLAN.md#其他待验证场景) | 任务切换、迟到回执、压缩图库子目录、快照更新后的定位及时间排序仍有边界情况。 | 按专项清单逐项验证，不把静态推断当成设备实测。 |
| P2-08 🔵 [视频网格](lib/shared/widgets/scene_widgets.dart#L151-L178) | `SceneGrid` 在 880 × 412 逻辑像素下底部溢出 19 像素。 | 按列宽、封面比例和字体缩放计算高度；复测媒体库、搜索、收藏及标签。 |
| P2-09 🔵 [清除搜索](lib/features/search/search_screen.dart#L29-L64) | 首次搜索完成后换词并立即清除，输入框为空，400 毫秒后仍发出第二次查询并显示结果。 | 清除时取消防抖计时器，超过防抖时间后仍显示搜索提示、无新请求。 |
| P2-10 🔵 [分页失败](lib/shared/providers.dart#L157-L186) | 媒体库下一页失败会将整页置为错误；[标签页](lib/features/tags/tag_browsing_screens.dart#L367-L429)已有内容时不显示分页错误。 | 首屏与追加错误分开处理，保留已加载内容和滚动位置；页尾重试原页，成功后不重复。 |

## 性能基线与优化顺序

**PERF-01 🔵 大目录同步排序。** [目录页面](lib/features/directories/directory_screen.dart#L249-L269)在判断是否加载视频前，已经调用了 [sceneIds](lib/features/directories/directory_index.dart#L303-L335)。先避免图片模式下的视频排序，再考虑预计算自然排序键、复用有序 ID 和后台排序。

本次用合成数据建立索引，视频均匀分布在 20 个子目录，文件名带随机数字，时间戳相同。递归查询根目录，预热一次后测三次，仅计 `sceneIds()` 调用，不含索引构建、网络和绘制。下表为 WSL2 下 Dart AOT 耗时，非 Android 帧耗时；时间戳相同会触发大量 ID 次级比较。

| 视频数 | 文件名自然排序 | 添加时间排序 |
|---:|---:|---:|
| 1,000 | 23–24 ms | 5 ms |
| 10,000 | 296–315 ms | 76–80 ms |

- **PERF-02 🔵 [收藏详情](lib/shared/providers.dart#L219-L225)**：目前最多并发 50 次单条请求，一条失败可影响整批。建议复用 `scenesByIds`，每批最多 30 个 ID。50 项从 50 次降到 2 次是目标，不是已测结果。
- **PERF-03 🟡 [图片排序与快照](lib/features/directories/directory_images.dart#L191-L218)**：换方向或重试详情时复用范围索引；测量[完整快照编码与保存](lib/features/directories/directory_providers.dart#L149-L168)耗时、内存和空间占用，再决定是否调整存储。不得直接丢弃旧缓存或偏好。

**P3 体验与维护**：搜索、收藏、筛选和“最近未看完”的已知限制见 [README](README.md#当前限制)。建议先补回归，再逐步分离播放器控制与界面、目录浏览与列表渲染。模块边界和存储迁移先评估，不与紧急修复捆绑。

## 本次修复与回归（2026-12-23）

- 已补充回归用例：`test/favorites_controller_test.dart`、`test/library_controller_test.dart`、`test/server_session_controller_test.dart`、`test/scan_restore_test.dart`、`test/directory_refresh_scan_test.dart`、`test/player_timeline_test.dart`、`test/scene_grid_layout_test.dart`、`test/directory_index_test.dart`。标记 🔵 的项目已通过模拟接口/单元与 Widget 回归，不等同于真机验证。
- 执行命令与结果：`flutter analyze --no-pub` 无问题；`flutter test --no-pub --reporter expanded` 全量通过（73 项）。
- 仍未验证：Android 真机播放、旋转、音频残留、覆盖升级、真实服务器扫描及大库帧耗时；PERF-03 仅做了未重复���索引的初步检查，未实测快照占用。

## 验证记录

以下是本次评估时执行的仓库命令及结果，不代表后续版本的验证结果。

```sh
flutter --version
flutter test --no-pub --reporter expanded test/server_session_test.dart test/scan_controller_test.dart test/directory_images_test.dart test/player_timeline_test.dart
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
```

- 相关测试 12/12 通过，静态分析 `No issues found!`，全量 46/46 通过。12 项包含在全量中。
- **仓库外临时验证**：`flutter test --no-pub --reporter expanded --concurrency=1 test` 的 10 个观察用例断言的是错误现象，均复现，不表示修复通过。播放器模拟首次未观察到 `dispose 2`，明确事件流异步取消回调后复测，记录到 `play 2` 在 `dispose 2` 之前。
- 独立执行 `flutter test --no-pub test/<文件名>`：`robustness_scan_restore_test.dart` 的 3 项、`robustness_scan_ui_test.dart` 和 `robustness_directory_refresh_test.dart` 各 1 项，按正确行为编写的 5 项断言均失败。随后单独执行 `flutter test --no-pub --reporter expanded test/queued_probe_test.dart`，只让追加轮失败，确认 P2-05。
- 临时性能命令：`dart perf.dart`、`dart compile exe perf.dart -o perf-aot`、`./perf-aot`。上述临时测试及性能脚本未纳入仓库，不能在项目根目录直接重跑；修复前应按表中场景补正式回归用例。
- **未验证**：未连接真实 Stash Server，未在真实服务器扫描；未在 Android 设备验证解码、转码、音频残留、手势、旋转、覆盖升级及真实大库性能。评估未改原生配置、插件或打包逻辑，未构建 APK。
