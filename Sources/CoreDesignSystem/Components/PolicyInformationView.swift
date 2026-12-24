import SwiftUI

// PRIVACY-ENTRY-V1: In-app documents, available offline from every time-tracking sheet.
private enum PolicyDocument: String, CaseIterable, Identifiable {
    case privacy
    case terms
    case acknowledgements

    var id: String { rawValue }

    var title: String {
        switch self {
        case .privacy: return "隐私政策"
        case .terms: return "用户协议"
        case .acknowledgements: return "第三方组件与授权说明"
        }
    }

    var sections: [PolicySection] {
        switch self {
        case .privacy:
            return Self.privacySections
        case .terms:
            return Self.termsSections
        case .acknowledgements:
            return Self.acknowledgementSections
        }
    }
}

private struct PolicySection: Identifiable {
    let title: String
    let body: String

    var id: String { title }
}

struct PolicyInformationLinksView: View {
    let accentColor: Color
    @State private var selectedDocument: PolicyDocument?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DSTheme.Spacing.sm) { links }
            VStack(spacing: DSTheme.Spacing.xxs) { links }
        }
        .frame(maxWidth: .infinity)
        .sheet(item: $selectedDocument) { document in
            PolicyDocumentView(document: document, accentColor: accentColor)
        }
    }

    private var links: some View {
        ForEach(PolicyDocument.allCases) { document in
            Button {
                selectedDocument = document
            } label: {
                Text(document.title)
                    .font(.footnote)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: DSTheme.PolicyLinks.minimumHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accentColor)
            .accessibilityHint("打开并阅读\(document.title)")
        }
    }
}

private struct PolicyDocumentView: View {
    let document: PolicyDocument
    let accentColor: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSTheme.Spacing.lg) {
                    Text("更新日期：2026年10月16日")
                        .font(.footnote)
                        .foregroundStyle(DSTheme.Colors.secondaryText)

                    ForEach(document.sections) { section in
                        VStack(alignment: .leading, spacing: DSTheme.Spacing.xs) {
                            Text(section.title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            Text(section.body)
                                .font(.body)
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(DSTheme.Spacing.lg)
            }
            .background(DSTheme.Colors.background.ignoresSafeArea())
            .navigationTitle(document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .tint(accentColor)
                }
            }
        }
    }
}

private extension PolicyDocument {
    static let privacySections: [PolicySection] = [
        .init(title: "适用范围", body: "本政策说明 WatchAndRead 在导入、阅读和播放个人媒体时如何处理数据。当前版本不要求注册账号，未集成广告或第三方行为统计服务。"),
        .init(title: "本地媒体与使用记录", body: "你选择导入的小说、漫画、音乐、视频及其封面、名称、阅读或播放进度会保存在本机。专注时长、完成数量、主题和播放器偏好用于继续阅读、继续播放及时光追踪展示。App 不主动将这些内容上传至开发者服务器。"),
        .init(title: "相册与文件权限", body: "相册选择器只向 App 提供你选择的内容；如系统已授予相册访问权限，App 也可能使用该权限读取所选视频的原始资源。文件选择器用于访问你指定的文件或云端文件。你可以在系统设置中管理相册权限。云端素材的下载还受对应服务提供商的政策约束。"),
        .init(title: "网络播放与无线传输", body: "使用网络直链、NAS 或云端资源时，App 会向你指定的服务器发送读取请求。服务器可能获得 IP 地址、资源路径和访问凭据，具体记录由该服务提供商管理。Wi-Fi 传输窗口打开期间会启动接收文件的局域网服务，关闭窗口后停止；请只在可信网络使用。HTTP 连接未加密，请谨慎传输敏感内容。"),
        .init(title: "连接凭据与备份", body: "你填写的网络地址及其中的账号、密码或访问令牌可能随媒体条目保存在本机清单和备份中。请避免使用高权限账号。系统设备备份也可能包含 App 数据；启用文件共享后，共享目录中的媒体可由已获设备访问权限的电脑读取。"),
        .init(title: "删除与控制", body: "你可以在各模块列表中删除媒体条目。删除可能同时移除对应的本地导入文件，操作前请保留原始文件。删除列表条目不等于清除全部统计、缓存或系统备份。若需移除本机 App 数据，可在系统储存空间中选择“删除 App”；“卸载 App”可能保留数据，云端及系统备份需另行管理。"),
        .init(title: "政策更新", body: "当数据处理方式变化时，我们会同步更新本页及更新日期。你可以随时从各模块“时光追踪”热力图下方重新查看本政策。")
    ]

    static let termsSections: [PolicySection] = [
        .init(title: "服务说明", body: "WatchAndRead 提供个人小说、漫画、视频和音乐的导入、阅读、播放与本地使用记录功能。网络资源的可用性、格式支持和访问速度取决于媒体本身、设备、网络及对应服务器。"),
        .init(title: "内容与使用权限", body: "请仅导入、访问和使用你有权使用的内容，遵守适用法律及资源提供商的服务条款。导入或保存链接不会赋予你复制、传播或公开播放他人作品的权利。请勿利用 App 侵犯著作权、隐私或其他合法权益。"),
        .init(title: "第三方服务", body: "你自行选择连接的云盘、NAS、媒体服务器等由其提供商运营。相关账号、费用、内容授权和服务规则由你与该提供商约定。请确认目标地址可信，并妥善保护连接凭据。"),
        .init(title: "数据与操作", body: "请保留重要媒体的原始文件和必要备份。删除条目、删除 App、设备故障或系统恢复可能影响本地内容与记录。遇到无法读取或播放的文件时，请先确认原文件、格式及权限。"),
        .init(title: "权利与责任", body: "App 的代码、图标和界面等权利归其各自权利人所有。第三方组件的权利与许可由对应条款约束。本说明不限制你依法享有的消费者权利，相关责任依适用法律确定。")
    ]

    static let acknowledgementSections: [PolicySection] = [
        .init(title: "系统组件", body: "当前视频播放使用 Apple AVPlayer / AVFoundation；相册选择使用 Photos / PhotosUI；文档与图像处理使用系统提供的 PDFKit、CoreText、Compression 及 zlib 等接口。系统组件的权利归其各自权利人，使用受相应系统与组件条款约束。"),
        .init(title: "字体与界面资源", body: "App 主要通过系统接口使用系统字体、SF Symbols 和系统材质。导入文件中的文字、图片、封面、音视频及其他内容，其权利仍归对应权利人所有。"),
        .init(title: "名称与第三方服务", body: "Apple、iCloud、WebDAV、Emby、Jellyfin 等名称用于说明平台、协议或兼容的服务类型，相关名称及商标归各自权利人所有。兼容说明不代表对应服务商对本 App 的背书或授权。"),
        .init(title: "许可范围", body: "本页不向你授予第三方内容或服务的额外使用权。如果后续版本引入需要随附许可或署名的组件，将在本页同步提供对应的许可信息。")
    ]
}
