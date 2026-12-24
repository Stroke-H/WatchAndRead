# iPhone 13～18 屏幕适配 V4

日期：2026-10-15。改动标记：`IPHONE-LAYOUT-V4`。

本轮采用五档逻辑宽度预设，加实际 UIWindow 大小与安全区。保留现有页面层级、排列顺序、列数、正文排版风格和交互流程，只调整组件尺寸、边距、避让范围与部分坐标计算。iOS 根据显示比例处理 Retina 像素，代码不拿物理像素直接当 UI 的 pt 使用。

## 五档预设

以下为常规竖屏显示的逻辑尺寸；运行时以当前窗口测量为准，而不是以机型名称强制选档。

| 档位 | 代表逻辑尺寸 pt | 对应范围 |
|---|---|---|
| compact390 | 390 × 844 | iPhone 13、13 Pro、14 基础款 |
| standard393 | 393 × 852 | iPhone 14 Pro；15、15 Pro；16 基础款 |
| large402 | 402 × 874 | iPhone 16 Pro；17、17 Pro；18 Pro |
| max430 | 428 × 926 / 430 × 932 | iPhone 13 Pro Max；14、15 Pro Max |
| max440 | 440 × 956 | iPhone 16、17、18 Pro Max |

本轮未核实到 iPhone 18 基础款的正式规格页面，所以没有编造这一机型的分辨率或硬件编号。其普通界面会依据运行时窗口尺寸进入上述档位或边界档位；不能声称完成了该机型的实机验证。

较窄/较宽的逻辑视口会按阈值回退到相邻档位；这不等于已经逐项验证了显示缩放、最大辅助字号、所有方向和所有系统版本。

## 组件预设值

| 组件（pt） | 390 档 | 393 档（参考） | 402 档 | 428–430 档 | 440 档 |
|---|---:|---:|---:|---:|---:|
| 共享顶栏水平边距 | 14 | 16 | 16 | 18 | 20 |
| 顶栏折线图宽度 | 44 | 48 | 48 | 52 | 54 |
| 收起搜索胶囊宽度 | 84 | 88 | 88 | 92 | 94 |
| Tab 栏高度 | 56 | 58 | 58 | 60 | 60 |
| Tab 栏外侧边距 | 18 | 20 | 20 | 22 | 24 |
| 悬浮画中画宽度 | 180 | 184 | 188 | 196 | 202 |
| 嵌入画中画高度（约） | 218.3 | 220 | 225.0 | 239.6–240.7 | 246.3 |
| 视频底部功能按钮高度 | 44 | 46 | 46 | 48 | 48 |
| 视频六按钮间距 | 6 | 7 | 7 | 8 | 8 |
| 音乐封面倍率上限 | 0.96 | 1.00 | 1.02 | 1.06 | 1.08 |
| 音乐主播放按钮直径 | 68 | 72 | 72 | 76 | 78 |
| 音乐操作按钮间距 | 24 | 28 | 28 | 32 | 34 |
| 漫画两侧翻页触控宽度 | 76 | 80 | 82 | 86 | 88 |

悬浮画中画高度随宽度保持原有比例；嵌入高度按现有 393pt → 220pt 比例缩放，并限制为屏幕高度的 30% 以内。音乐封面还受可用高度预算约束，避免矮视口只放大封面却挤掉其他控件。

## 修改清单

1. **统一尺寸来源**：在 `DSTheme.swift` 增加 PhoneLayoutMetrics、五档参数、环境值和窗口测量器。测量器作为背景附着，不插入占位，不改页面结构；键盘不会被误当成设备屏幕高度。
2. **根页面和弹层**：RootTabView 在所有 sheet 外层注入预设，使主页面与音乐弹层继承相同尺寸。Tab 的四项排列、选中动画和显示条件保留。
3. **共享顶栏和搜索**：只调整左右边距、折线图宽度和搜索胶囊收起宽度，保留现有材质、颜色和动画。
4. **悬浮画中画**：替换固定屏幕读取，按预设微调大小；测量父容器的全局原点，将窗口安全区转换成局部拖拽边界，避免重复计算顶部偏移；底部避让 Tab。
5. **嵌入画中画**：将固定 220pt 改为随窗口宽度的小幅变化，保留现有视频画布、控制层和等比适应方式。
6. **全屏视频**：竖屏顶部和底部以实际安全区加边距定位。保留内部旋转方案，横屏左右按顶部开孔需要的空间保守避让；六等分按钮只微调间距和高度，不换行重排。
7. **音乐全屏页**：三套封面绘图坐标保持原样，仅同步缩放绘制与占位；微调主播放按钮和操作间距。歌曲标题、进度、按钮与封面的顺序不变。
8. **小说正文**：统一安全区数据；首次窗口测量或安全区变化后重新核对分页尺寸。没有改正文默认字号和排版边距；沿用现有字符位置恢复逻辑。
9. **顶部灵动岛区域**：保留此前全局转局部坐标修复。传统灵动岛沿用原有 126 × 36.67pt 环，大安全区使用相应高度；刘海与未校准的新开孔保留两侧按钮，不绘制冒充精确贴边的旧尺寸环。
10. **正文选集弹窗**：菜单宽度和最大高度受当前视口限制，仍从按钮下方弹出，不恢复半屏 sheet。
11. **漫画正文**：两侧翻页触控区按档微调；竖向画页改为滚动容器可用高度的 95%，不再拿整块屏幕高度计算嵌入视频下方的画页。

## 改动文件（8 个）

- [DSTheme.swift](Sources/CoreDesignSystem/DSTheme.swift)
- [GlassComponents.swift](Sources/CoreDesignSystem/Components/GlassComponents.swift)
- [RootTabView.swift](Sources/WatchAndReadApp/RootTabView.swift)
- [VideoPiPViews.swift](Sources/FeatureVideo/VideoPiPViews.swift)
- [VideoModule.swift](Sources/FeatureVideo/VideoModule.swift)
- [MusicModule.swift](Sources/FeatureMusic/MusicModule.swift)
- [NovelModule.swift](Sources/FeatureNovel/NovelModule.swift)
- [ComicModule.swift](Sources/FeatureComic/ComicModule.swift)

本轮没有修改音乐/视频互斥仲裁、媒体导入或存储服务。

## 验证与边界

- Swift 语法解析通过；Xcode Debug、generic/platform=iOS、CODE_SIGNING_ALLOWED=NO 完整构建通过。
- 保存了八个文件的修改前后快照和差异；验证回退可以重建修改前内容。
- 尚未进行覆盖这些机型的真机截图和交互回归，不能把编译成功当成全部设备已视觉验收。
- iPhone 18 Pro / Pro Max 普通布局已按 402/440pt 档处理；其新灵动岛的精确开孔环暂不绘制，需实测后补充参数。常规顶部操作仍保留。
- 传统灵动岛的既有环形尺寸也没有在每部机型上重新实测；系统临时展开灵动岛时，自绘环无法读取并跟随其形态。

建议验收：每档至少一台，覆盖书架/漫画列表/视频/音乐列表、正文无 PiP 与有 PiP、选集弹窗、音乐三种封面、视频左右横屏、悬浮窗拖到四边，以及正文退出后底部栏恢复。重点检查 13/14 基础款刘海和 18 Pro 新开孔。

## 资料来源

界面以窗口和安全区为准，遵循 [Apple 布局指南](https://developer.apple.com/design/human-interface-guidelines/layout)。代表分辨率核对了 [iPhone 13](https://support.apple.com/ro-ro/111872)、[13 Pro Max](https://support.apple.com/en-euro/111870)、[14 Pro Max / 15 Pro 对比](https://www.apple.com/iphone/compare/?modelList=iphone-14-pro-max%2Ciphone-15-pro%2Ciphone-14-pro)、[18 Pro / Pro Max 官方规格](https://www.apple.com/iphone-18-pro/specs/)。传统岛机型硬件标识参考 [DeviceKit 的设备映射数据](https://github.com/devicekit/DeviceKit/blob/master/Source/Device.generated.swift)，未引入该库或复制其实现。

## 回退

本轮开发前的本地备份快照未纳入版本控制。
