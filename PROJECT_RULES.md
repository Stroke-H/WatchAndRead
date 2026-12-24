# WatchAndRead 项目开发规范与架构准则 (Project Rules)

## 1. 架构与模块隔离 (Architecture & Modularization)
为了保证“小说、漫画、视频、音乐”四大模块完全隔离且代码互不影响，项目采用 **基于 SPM (Swift Package Manager) 的本地多包/多模块架构**。

- **App 宿主 (AppTarget)**: 仅负责 App 启动生命周期、路由注册和底部 TabBar 组装。
- **业务模块 (Features)**: 彼此之间**绝对隔离**，禁止相互 `import`。
  - `FeatureNovel` (小说阅读器)
  - `FeatureComic` (漫画阅读器)
  - `FeatureVideo` (视频播放器)
  - `FeatureMusic` (音乐播放器)
- **核心基础层 (Core)**: 存放所有业务模块共同依赖的通用代码。
  - `CoreDesignSystem` (设计系统：颜色、字体、毛玻璃组件)
  - `CoreStorage` (本地存储：数据库操作 SwiftData / CoreData)
  - `CoreFileIO` (文件管理与解压：处理本地文件导入与沙盒管理)

## 2. 代码统一规范 (Coding Standards)
- **编程语言**：Swift。
- **UI 框架**：全面使用 SwiftUI，以发挥原生动效和液态玻璃材质的最佳性能。
- **架构模式**：采用 MVVM (Model-View-ViewModel) 模式。View 仅负责声明式 UI 渲染，所有业务逻辑和状态流转必须放在 ViewModel 中。
- **代码风格**：
  - 强制引入 `SwiftLint` 进行静态代码检查，消除格式差异。
  - 类型名（Class, Struct, Protocol）使用大驼峰 `UpperCamelCase`。
  - 变量与函数使用小驼峰 `lowerCamelCase`。
  - 避免冗长的函数，超过 50 行的视图或逻辑应考虑拆分。

## 3. 统一 UI 设计规范 (UI Design System)
- **液态玻璃材质 (Liquid Glass)**：
  - 菜单栏、导航栏、底部播放条、弹窗背景等，统一使用系统原生材质。
  - SwiftUI 中统一调用 `.background(.ultraThinMaterial)` 或 `.background(.regularMaterial)`。
- **Design System 集中管理**：
  - 颜色 (Colors)、间距 (Spacing)、圆角 (Corner Radius)、排版 (Typography) 必须定义在 `CoreDesignSystem` 中。
  - 任何业务 UI 代码中**严禁硬编码 (Hardcode)** 颜色（如 `Color.red`）或尺寸（如 `.padding(15)`），必须使用规范常量（如 `.padding(.ds_medium)`）。
- **暗黑模式 (Dark Mode)**：必须无缝支持深色/浅色模式切换，避免大块纯白或纯黑，善用半透明材质。

## 4. 本地文件处理原则
- 统一使用 `fileImporter` 进行本地文件导入。
- 获取到文件后，必须统一拷贝到 App 沙盒的 `Document` 目录下对应子文件夹 (`/Novels`, `/Comics`, `/Videos`, `/Musics`)。
- 注意文件读取的权限释放，避免内存泄漏（尤其是解析大体积视频和解压漫画 ZIP 压缩包时）。

## 5. 新增或修改页面的必检项

每次完成新页面、弹窗、抽屉、菜单或现有页面调整后，必须进行以下两项代码检查，并在交付说明中如实区分代码检查、编译检查和设备验证结果。

### 5.1 白天 / 黑夜模式
- 页面背景、正文、标题、辅助文案、输入框、边框、空状态和按钮状态必须适配浅色与深色模式，优先使用 `DSTheme` 的系统语义颜色和原生材质。
- 新建、重命名、确认等系统弹窗必须继承所在页面的外观；除明确的产品要求外，不强制固定浅色或深色模式。
- 不得将整页或普通列表项固定为黑底白字。媒体画面上的遮罩文字应单独检查对比度。
- 实际进行界面验证时，分别确认浅色和深色下的可读性、选中态与禁用态；未进行设备验证时须明确说明。

### 5.2 自适应刷新
- 新页面及独立呈现的 sheet / fullScreenCover 应接入现有 `.enableGlobalAdaptiveHighRefresh()`，并确认交互、滚动和弹出动画使用统一的 `AdaptiveHighRefreshManager`。
- 系统 alert / confirmationDialog 从已接入的宿主页面呈现，继承现有窗口级触控调度。
- 使用既有窗口级安装器的去重机制，不重复创建刷新驱动，不在静止页面常驻强制 120Hz；保留系统、设备刷新率上限与低电量模式的调度策略。
- 修改完成后，检查这两项是否覆盖本次涉及的全部页面；编译通过不能替代设备上的显示或刷新率验证。

## 6. 导入查重与确认
- 四个模块的用户导入必须使用并等待 `StorageCoordinator.importItem` / `importItems`，不得直接调用底层 `addItem` / `addItems` 绕过查重。
- 在同一模块按原始文件名查重，忽略扩展名、大小写、全半角以及导入生成的副本编号；保留原始文件名以免重命名影响后续判断。相册资源可辅助使用系统提供的资源标识。
- 相似只作为提示，不自动认定内容完全相同。由用户选择取消或继续；批量导入逐项确认，只有已确认入库的条目可以触发自动播放/打开。
- 同名文件必须保存为独立副本，禁止在确认前覆盖已有文件；取消时只可清理本次新增且未被引用的暂存副本，保留源文件和已有资源。
