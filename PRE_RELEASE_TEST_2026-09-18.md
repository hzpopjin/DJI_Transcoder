# 上线前测试与遗留问题 · 2026-09-18

原始检查结论：当时建议暂缓上线。下方发现为修复前快照。

## 用户授权后的修复

- 有限访问保存直接使用 PHAssetCreationRequest，不创建、获取或加入专用相簿；完整访问仍保存到 Pocket Helper 相簿。相簿查询统一限制在完整授权下。
- 成功输出标识单独保存在本机 UserDefaults，用于有限访问时识别副本，清空历史后也避免重复导入。
- 体积差仅计入 completed/readyToDelete 且具有输出标识和有效输出大小的任务；中英文首页和历史文案改为“压缩体积减少”，不再表述为已释放空间。
- 单条移除先清理工作文件再删除记录；清理失败保留记录，数据库删除保存失败回滚，并将具体错误加入信息中心。活动任务先等待取消完成再执行相同流程。
- 新增两项回归用例：未完成/未保存任务不贡献压缩体积，以及临时目录已经清理时单条移除仍正常持久化。
- 无签名 iOS build-for-testing 编译通过（含新增测试），日志 `/tmp/pocket-final-fixes-testbuild.log`；这只证明测试目标可编译，运行断言仍受模拟器不可用阻塞。
- 修复后无签名 Release 构建通过，日志 `/tmp/pocket-final-fixes-release.log`。未声称真机或模拟器交互通过，原 actor isolation 警告仍在。

## 发现

### P1：有限照片权限下仍强制依赖用户相簿，转换后的保存可能失败

- 位置：`Pocket Helper/Services/PhotoLibraryService.swift:377`。
- 路径：允许有限照片访问 → 手动选择已允许的素材 → 转换 → save 无条件调用 ensureOutputAlbum，再强制要求得到 Pocket Helper 相簿。
- Apple 明确说明有限访问下不能创建或获取用户相簿。因此先前增加“管理已允许照片”仅解决导入授权范围，未解决输出保存。即便输入已正确授权，仍无法完成这条流程。
- 建议：有限访问直接创建图库资产，跳过专用相簿的查找、创建与加入；完整权限才维护专用相簿。同时审查依赖输出相簿的防重复转换逻辑，有限权限下使用已保存输出标识进行识别。
- 证据为源码与官方 API 约束；本次未执行真机复现。依据：[Apple 有限照片权限说明](https://developer.apple.com/documentation/PhotoKit/delivering-an-enhanced-privacy-experience-in-your-photos-app?changes=_1&language=objc)。

### P2：“已节省空间”统计包含未完成任务，且不等于实际腾出空间

- 位置：`Pocket Helper/Models/PersistenceModels.swift:47`；`Pocket Helper/Views/DashboardView.swift:18`。
- savedBytes 为 max(0, originalBytes - outputBytes)，首页对全部任务直接求和。新建任务已有 originalBytes，但 outputBytes 默认 0，意味着已知大小的排队/失败任务也会贡献整份原片大小。
- 例：添加 100 MB 素材、尚未开始转换，便可能计为节省 100 MB。
- 完成转换但保留原片时，原片和副本都在图库里，实际占用增加，仍显示“已节省”也不准确。
- 建议仅统计已成功保存且验证的压缩结果，文案明确为“压缩体积减少”；若要显示实际释放空间，需另行跟踪原片删除结果，不能只由大小差推导。

### P2：历史单条“移除”仍吞掉清理/保存错误

- 位置：`Pocket Helper/Views/HistoryView.swift:60` → `Pocket Helper/Services/ProcessingCoordinator.swift:413`。
- 上轮错误提示只覆盖 clearHistory。单条移除仍先删除记录，再忽略 cleanupTemporaryFiles 返回的 Error，并用 try? 保存数据库。
- 清理失败时可能既没有提示，又失去通过这条历史重试清理的入口；保存失败也没有明确告知。
- 建议复用清空历史的错误上报和失败保留策略。队列清空同样忽略这些错误，宜统一处理，但不能在异步取消完成前删除活动任务的工作目录。

## 本轮验证

- Xcode 27.0（27A266a），全新 DerivedData 路径 `/tmp/PocketLaunchAudit`。
- generic iOS、Release、CODE_SIGNING_ALLOWED=NO：BUILD SUCCEEDED。日志 `/tmp/pocket-launch-release.log`。
- 主应用与实时活动扩展实际产物均为 1.0（260918.1），最低系统 18.0。
- 已核对 Next / 下一步、管理已允许照片、未知大小、历史清理错误的中文资源进入产物。
- App 与 WhatsNewKit 的隐私清单存在且可解析；三种语言的离线政策存在。
- git diff --check 通过。
- 自动测试实际尝试失败于目的设备解析：没有可用 iPhone 17 Pro Max 模拟器。simctl list runtimes 返回空数组。未执行测试断言，不能记为测试通过或代码断言失败。日志 `/tmp/pocket-launch-tests.log`；结果路径 `/tmp/PocketLaunchAudit-tests.xcresult`。
- 既有 PhotoLibraryService.swift:541 的 actor isolation 警告仍在，应跟进取消回调的隔离设计。本次没有将其直接判定为崩溃证据。

## 尚未完成的上线验收

- iPhone/iPad 实际界面、有限/拒绝/完整权限、增加授权后重选、有限权限下保存与再次启动。
- 真实 HDR/Live Photo/4K 媒体回归、低空间、暂停/取消、杀进程恢复、保存后播放、输出缺失时阻止删除原片。
- 历史清理失败故障注入和消息持久化：信息中心仍依赖同一数据库，数据库持续不可写时，当前进程有提示不代表重启后消息必然保留。
- 签名 Archive、Validate App、TestFlight 与 App Store Connect 元数据/新构建选择。

不能以本轮编译成功替代上述验收，也未引用以前的测试数量作为当前通过数。

## Git 整合版本 · 260918.2

- 整合中英文资源、界面与图标更新、有限照片权限处理、压缩体积统计和历史清理修复，以及商店文案与复查记录。
- 修复首页累计压缩体积文案绕过本地化的问题。
- 主应用与实时活动扩展 Debug/Release 构建号统一为 260918.2；已核对 Release 产物。
- 无签名 iOS Release 构建通过；日志 `/tmp/pocket-helper-git-release.log`。
- Debug build-for-testing 通过，含现有回归测试；日志 `/tmp/pocket-helper-git-testbuild.log`。测试运行所需模拟器不可用，本次未执行测试断言或真机验收。
- 既有 Swift 并发相关警告仍需后续处理。
