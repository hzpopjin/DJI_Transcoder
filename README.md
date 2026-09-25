# Pocket Helper · 口袋相机助手

面向 DJI 相机素材的 iOS 本地媒体处理工具，使用 SwiftUI、PhotoKit 和 AVFoundation。项目由独立开发者维护，与 DJI 无隶属关系。

## 功能

- 将照片转换为 HEIF/HEIC、视频转换为 HEVC MOV。
- 处理 Live Photo 配对资源，尽可能保留拍摄信息及 HDR 元数据。
- 从 `DJI Album` 扫描或手动选择素材，管理转换队列与历史记录。
- 输出经校验后保存到照片图库；删除原片需用户确认。
- 支持简体中文、繁体中文和英文，以及实时活动和后台处理。

## 构建

最低运行版本为 iOS 18.0。当前工程使用 Xcode 27.0（27A266a）；更旧工具链尚未验证。部分后台能力需要更高系统版本和真机验证。

1. 克隆仓库，打开 `DJI_Transcoder.xcodeproj`。
2. 等待 Swift Package Manager 解析锁定的 WhatsNewKit 2.2.1。
3. 选择共享 scheme `Pocket Helper`，选择可用的 iOS 模拟器运行。
4. 真机运行时，为 App、Live Activity 扩展和测试 target 设置自己的签名团队与 Bundle ID，扩展 ID 应使用 App ID 作为前缀。工程内现有标识属于原项目。
5. 如果更改 App ID，请同步检查 `PocketHelper-Info.plist` 与 `ProcessingCoordinator.backgroundTaskPattern` 中的后台任务标识，保证两者一致；独立分发时也应更新 URL scheme、品牌与支持信息。

无需签名的编译检查：

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project DJI_Transcoder.xcodeproj \
  -scheme 'Pocket Helper' \
  -configuration Release \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/PocketHelper-OpenSource-Build \
  CODE_SIGNING_ALLOWED=NO build
```

在 Xcode 使用 Product → Test 运行测试；需要已安装的 iOS Simulator runtime。编译通过不能替代真机上的相册权限、HEVC/HDR、Live Photo、删除确认及后台任务验证。请使用已备份的测试素材。

## 项目结构

| 路径 | 内容 |
| --- | --- |
| `Pocket Helper/` | App、媒体管线、界面与本地化 |
| `Pocket Helper Shared/` | App 与扩展共享模型 |
| `Pocket Helper Live Activity/` | 实时活动扩展 |
| `Pocket HelperTests/` | 单元测试 |
| `Website/` | 产品支持与隐私页面 |
| `Design/` | 设计源文件、商店素材与预览 |

实现约束见 [开发文档](DEVELOPMENT.md)，贡献方式见 [CONTRIBUTING.md](CONTRIBUTING.md)，依赖声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。带日期的发布审查文件是历史快照，不代表当前版本已完成发布验证。

## 许可证

本项目采用 [MIT License](LICENSE)，Copyright (c) 2026 hzpopjin。WhatsNewKit 的许可单独保留在 [第三方许可文件](Pocket%20Helper/Resources/WhatsNewKit-LICENSE.txt)。
