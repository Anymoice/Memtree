## Memtree 0.7.0：100% 苹果原生系统控件架构（Xcode 27 原生 Liquid Glass 兼容分支）+ 应用内检查更新修复

**1. 彻底移除手写仿制组件，全面切换为 100% Apple 原生系统控件（双端一致 + 向下兼容分支）**
- **Xcode 27 原生 SDK 构建 + `#available` 兼容分支**：基于 Xcode 27 编译原生 Liquid Glass 系统组件，同时通过 `#available(iOS 26.0, macOS 26.0, *)` 向下兼容至 iOS 17+ 与 macOS 14+。
- **原生系统 `TabView` 与 `NavigationSplitView`**：移除手写悬浮 TabBar，全面换用 SwiftUI 原生 `TabView` + `Tab` API（支持系统原生液态玻璃透镜形变、待复习数字角标 `.badge()` 与下滑自动最小化 `.tabBarMinimizeBehavior(.onScrollDown)`）；macOS 采用原生悬浮玻璃侧边栏。
- **原生系统导航栏、边缘侧滑返回与 `.toolbarTitleMenu`**：移除所有隐藏系统导航栏的自绘返回键与顶部悬浮条，恢复 iOS 原生边缘滑动手势返回与导航栏玻璃过渡；思维导图顶部接入原生文档标题下拉菜单（重命名、聚焦、展开层级、新卡上限、PNG 导出与系统分享、`.apkg` 导出）以及原生分段视图切换器。
- **原生 `.searchable`、分段 `Picker`、`.inspector` 与 `.buttonStyle(.glass)`**：
  - 「文件」与「卡片」页面全面改用系统原生 `.searchable` 搜索栏；
  - 「卡片」难度筛选与导图连线/视图切换全面改用原生 `.pickerStyle(.segmented)`；
  - 导图配色与结构面板升级为原生 SwiftUI `.inspector(isPresented:)`（Mac / iPad 侧边检查器，iPhone 原生可拖拽半屏面板）；
  - 思维导图底部编辑栏、缩放胶囊与模式提示全面包裹于原生 `GlassEffectContainer` + `.glassEffect`，并新增 iOS 导图行内编辑原生键盘工具栏（`.keyboard` placement）；全局操作按钮升级为原生 `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)`，搭配全平台声明式 `.sensoryFeedback`。

**2. 修复应用内「检查软件更新」与私有/公有仓库安装包下载**
- **精准解决私有仓库 404 漏检问题**：新增本机钥匙串加密存储的「GitHub 访问令牌」配置项，并在 macOS 端**自动零配置识别复用本机 GitHub CLI (`gh`) 登录凭证**；未授权访问私有仓库时给出清晰指引，不再误报“尚未发布版本”。
- **多通道容灾更新检测与私有二进制直链下载**：依次通过 GitHub Releases API、Releases 列表以及无速率限制的 `releases.atom` 订阅源检测最新版本；支持通过 GitHub Asset API（`Accept: application/octet-stream`）直接下载私有或公开仓库中的 macOS `.zip` / `.dmg` 与 iOS `.ipa` 安装包，并在 iOS 端下载完成后一键调起原生 `ShareLink` 交由 AltStore / SideStore 签名安装；macOS 端在只读卷或 AppTranslocation 环境下自动回退为下载并挂载 `.dmg`。

> macOS 版本未经 Apple 公证：首次打开请在「访达 → 应用程序」中右键 Memtree →「打开」。
> iOS 版本为未签名 IPA：请使用 AltStore / SideStore / Sideloadly 用自己的 Apple ID 签名安装。
