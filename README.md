# 烧饼社区 iOS 客户端（ShaoBing）

[烧饼社区 (linux.sb)](https://linux.sb/) 的非官方原生 iOS 客户端，主打轻量、省电、低发热与流畅体验。

![烧饼社区 iOS 客户端预览](assets/preview.png)

## 特性

- **原生界面与系统组件**。使用 Swift 5、SwiftUI、UIKit 和系统 `libxml2` 构建，登录与人机验证使用系统 WebKit。[下载最新未签名 IPA](https://github.com/Evander-8/ShaoBing/releases/latest)。
- **话题活动**。查看随机红包、讨论红包、抽奖和聚宝盆详情。点击回复楼层旁的积分标签，可查看原站提供的到账与扣税明细。
- **投票与回复**。支持单选、多选和资源可用性投票。兼容的人机验证控件直接显示在回复编辑器中，特殊表单可在应用内打开原站页面。聚宝盆付费回复会在提交前提示所需积分和剩余次数。
- **底部五栏结构**：话题、目录、搜索、通知、我的。
- **节电与低功耗媒体加载**：
  - 支持手动省电模式，以及低电量、设备升温、低数据模式自动收紧加载策略。
  - 头像（8 MiB）、表情（12 MiB）、正文图（64 MiB）独立磁盘缓存与清理，内存警告仅释放内存缓存。
  - 共享图片请求末位取消、流式下载大小限额、按显示尺寸降采样与解码复用。
- **长帖阅读增强**：只看楼主 / 指定用户、帖内搜索、跳转楼层、按账号记忆阅读进度、引用定位与高亮、单条 / 全部折叠与楼层分享。
- **统一编辑器与草稿箱**：发布主题、回复、编辑主题、编辑回复共用同一编辑器，支持逐张图片上传状态与失败重试、排序、粘贴、压缩与尺寸检查、分块 Markdown 预览及按账号隔离的四类草稿箱（500 ms 防抖、退出与后台保存）。
- **通知校准与原生定位**：支持仅条数提醒 / 显示内容预览、免打扰时段、通知合并与角标校准，分类列表支持空页继续翻页，点击通知原生跳转私信、话题楼层、积分、打赏与称号页。
- **账号隔离与隐私保护**：本机书签、浏览历史、已读标记与搜索记录按 UID 隔离，提供无痕浏览模式、Face ID / 密码应用锁与切后台隐藏页面预览。
- **可靠性校验**：严格校验删除表单目标与积分报价，区分成功、失败、未确认与登录过期。

## 环境要求

- iOS 17.0+
- Xcode（Swift 5 / `PBXFileSystemSynchronizedRootGroup`）

## 目录结构

- `ShaoBing/`：主 App 源码与资源（`Assets.xcassets`、`PrivacyInfo.xcprivacy`）
- `ShaoBingTests/` 包含离线 XCTest 回归测试，覆盖话题活动、投票、回复表单、操作校验、通知、阅读、媒体、草稿、编辑器与本机记录。
- `App.xcconfig` / `Info.plist`：版本号、权限描述与后台刷新配置

## 构建与测试

### 运行单元测试（模拟器）

```bash
xcodebuild test \
  -project ShaoBing.xcodeproj \
  -scheme ShaoBing \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO
```

### 构建未签名 Release 真机包

```bash
xcodebuild \
  -project ShaoBing.xcodeproj \
  -scheme ShaoBing \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
```

产物为 `Build/Products/Release-iphoneos/ShaoBing.app`，可自行放入 `Payload/` 后压缩为 `.ipa` 并使用自签工具安装。

## 说明

- 本项目为非官方客户端，与 `linux.sb` 官方无隶属关系。
- 后台通知受 iOS 后台刷新调度机制限制，无法承诺实时推送；开启「显示通知内容」会在抓取预览时将原站对应通知标为已读。
