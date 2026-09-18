# 口袋相机助手送审复查 · 2026-09-18

范围：当前工作区（包含既有未提交修改）、照片授权与有限访问、媒体保存/删除保护、隐私资源、发布配置、商店文案及无签名 Release 构建。本次只新增此报告，没有修改业务代码，没有上传或提交审核。

结论：审核指出的按钮问题已在当前源码修正；建议完成下列整改并验证有限照片访问后再重新提交。此结论不代表已验证 App Store Connect 中的二进制。

## 本轮修复结果（用户授权后）

- 已修复以下 P1/P2 项：有限照片权限增加系统“管理已允许照片”入口；对读取失败提示增加对应素材授权后重新选择，不再要求完整图库访问。使用系统有限图库编辑器，仍需真机验证取消、添加、再次导入的完整交互。
- 中英文权限说明改为读取允许访问的媒体、保存转换副本及单独确认原片删除；保留 Next / 下一步。
- 预览未知大小改为“读取后确定”，混合已知/未知资源也不再显示不完整总和；移除固定 48% 输出预测，改为“转换后确定”。
- 主应用和实时活动扩展 Debug/Release 构建号均改为 260918.1，已核对 Release 产物主应用和扩展的实际 CFBundleVersion；测试 target 的独立版本号未修改。
- 修复后无签名 Release 构建通过，日志 `/tmp/pocket-fix-release.log`。已验证新增中文资源进入产物，git diff --check 通过。既有取消处理 actor isolation 警告仍存在。模拟器运行时问题尚未解决，因此本轮没有宣称交互或测试通过。
- 下方问题描述保留为修复前证据，原报告“只新增报告”指初次审查阶段。

## 修复前发现

### P1：有限访问下，选择器能选到的媒体不一定可以导入

- `Pocket Helper/Services/PhotoLibraryService.swift:262` 主要取得 PhotosPickerItem.itemIdentifier，随后 `:230` 用 PHAsset.fetchAssets 解析；未提供普通图片/视频的文件传输导入路径。
- 触发步骤：系统权限只允许照片 A → App 内“选择素材”选择尚未授权的 B → 选择器可返回 B，但 PhotoKit 仍不能读取 B，最终归为不可读取或无法取得标识。
- 首页 `Pocket Helper/Views/DashboardView.swift:83` 表示可手动选择，却没有管理有限访问范围的按钮。部分失败提示还要求完整访问（ProcessingCoordinator.swift:299），而给 B 单独增加授权即可解决，不必要求整个图库。
- 建议：增加系统有限图库管理入口，并在读取失败时提供增加所选素材授权的恢复路径；或支持系统选择器返回文件的独立处理路径。用真机验证“已授权 A”和“未授权 B”两条路径。
- 这是代码与官方 API 语义确认的路径缺口，本次没有真机复现。Apple 明确说明 picker 选择不会改变可读取的 PHAssets：[Meet the new Photos picker](https://developer.apple.com/videos/play/wwdc2020/10652/)。

### P2：权限前说明与实际行为不一致

- `Pocket Helper/Localizable.xcstrings:3011` 中文仍写“授权后会自动将照片转为 HEIF、视频转为 HEVC，并完整保留…”。
- `Pocket Helper/Services/AppSettings.swift:6` 默认自动转换为 false；首次还有预览确认。“自动转换”描述不符合首次实际流程，“完整保留”也超出了有限校验和设备兼容性可支持的保证范围。
- 建议使用中性用途说明，例如：“用于读取你允许访问的照片和视频，并将转换后的副本保存到照片图库。转换前可确认素材，删除原片需另行确认。”保持“下一步”按钮。
- 这是进一步改善准确性，不是断言 Apple 一定会因为该说明拒审。

### P2：旧系统将未知大小显示为 0

- `Pocket Helper/Services/PhotoLibraryService.swift:632` 仅在 iOS 27 使用 dataSize，旧系统和取不到大小时返回 0。
- `Pocket Helper/Views/DashboardView.swift:323` 将其直接显示为原始大小，并乘以 0.48 显示预计输出。支持的 iOS 18/26 用户会看到真实非空素材为 0，预计输出也为 0；固定 48% 也没有结合质量和编码类型。
- 建议未知时显示“读取后确定”，不要把未知数据当成零或据此估算。转换完成后的实际大小来自文件，此问题针对转换前预览。

### 发布事项：重新上传前更换构建号

- 主应用和扩展当前 Release 配置及本次产物均为 1.0（260914.1），与审核信中的构建相同。
- 重新上传修改后的二进制前，确保最终构建号递增且主应用/扩展一致；若由 Xcode Cloud 自动管理，以最终归档和后台值为准。不能只回复审核消息而继续选用旧二进制。

## 已确认的修正与保护

- 首次授权按钮为 Next，简体中文为“下一步”（DashboardView.swift:60）；由点击触发系统请求。未发现其他业务代码授权请求入口。
- 拒绝权限后使用“打开系统设置”；设置和隐私政策入口仍可进入。
- 有限权限不执行自动扫描，保留手动选择入口，但存在上面列出的范围扩展缺口。
- 删除原片前会重新获取输出资产并校验类型/Live Photo 资源，无法确认时保留原片；原片删除仍通过 PhotoKit 系统确认。
- 媒体校验已补尺寸、方向、帧率、部分关键元数据和 HDR 信息；数据库初始化失败提供恢复界面；媒体标识日志使用 private。
- 本次 Release 产物包含 App 和 WhatsNewKit 的 PrivacyInfo.xcprivacy、三种语言的离线隐私政策。主应用和扩展的非豁免加密字段均为 false；目标设备为 iPhone/iPad，最低 iOS 18。
- 本地商店描述明确第三方工具身份、iCloud 下载以及 4K60/120 实验性限制。

## 验证结果与边界

- 无签名 generic iOS Release：BUILD SUCCEEDED。日志 `/tmp/pocket-audit-release.log`，产物 `/tmp/PocketAudit0918/Build/Products/Release-iphoneos/Pocket Helper.app`。
- 仍有 PhotoLibraryService.swift:529 的 actor isolation 警告（取消处理从非隔离上下文调用 MainActor 方法）。建议后续明确请求状态对象的隔离设计，但本次未据此认定运行时崩溃。
- 现有测试尝试：TEST FAILED，原因是安装测试宿主时提示 “The iOS 27.0 simulator runtime is not available”。不是断言失败；不能引用历史通过数量作为本次通过。日志 `/tmp/pocket-audit-tests.log`，结果 `/tmp/PocketAudit0918-tests.xcresult`。
- 运行时列表存在同一 iOS 27 标识的两个不同 build，本次未清理或修改模拟器环境。
- 未完成本次 iPhone/iPad 可视交互与真机媒体验收、签名 Archive/Validate App、TestFlight 或 App Store Connect 字段核验。

送审前应验证：首次安装 → 跳过/完成引导 → 下一步 → 拒绝/有限/完整访问；拒绝后恢复权限；有限范围外素材的恢复；普通视频、Live Photo、HDR 保存播放；输出被删除后原片删除被阻止；iPad 横竖屏和多任务。

App Store Connect 仍需人工核对当前选中的新构建、公开隐私政策和支持 URL、隐私标签、截图、审核备注。当前没有后台证据，不能判定这些字段有误。[Apple 审核指南](https://developer.apple.com/app-store/review/guidelines/#privacy)要求应用内及商店元数据均提供隐私政策。
