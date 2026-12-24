import Foundation
import Security

// SHARE-POOL-API-V1: Only HTTPS reaches the app; database credentials stay on the server.
enum SharePoolServiceError: LocalizedError {
    case message(String)
    case http(Int, String)
    var errorDescription: String? {
        switch self {
        case .message(let text), .http(_, let text): return text
        }
    }
}

struct RemoteSharePage: Decodable, Sendable {
    let id: UUID
    let remoteID: Int
    let userName: String
    let title: String
    let author: String
    let quoteText: String
    let chapterTitle: String
    let userReflection: String
    let timestamp: Date
    let themeName: String
    let likesCount: Int?
    let isLiked: Bool?

    var localItem: SharePoolItem {
        SharePoolItem(id: id, title: title, author: author, quoteText: quoteText,
                      chapterTitle: chapterTitle, userReflection: userReflection,
                      timestamp: timestamp, likesCount: likesCount ?? 0, isLiked: isLiked ?? false, themeName: themeName,
                      userName: userName, remoteID: remoteID)
    }
}

struct SharePoolComment: Decodable, Identifiable, Sendable {
    let id: Int
    let requestID: UUID
    let parentID: Int?
    var parentUserName: String? = nil
    var parentContent: String? = nil
    let userName: String
    let content: String
    let timestamp: Date
    let isMine: Bool
    let isDeleted: Bool
}

struct SharePoolCommentPage: Decodable, Sendable {
    let items: [SharePoolComment]
    let nextBefore: Int?
}

struct SharePoolLikeState: Decodable, Sendable {
    let likesCount: Int
    let isLiked: Bool
}

actor NovelSharePoolAPI {
    static let shared = NovelSharePoolAPI()
    private var sessionTask: Task<String, Error>?
    private struct Failure: Decodable { let detail: String }

    private func baseURL() throws -> URL {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SharePoolAPIBaseURL") as? String,
              let url = URL(string: raw), url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw SharePoolServiceError.message("分享服务尚未配置，请先配置 HTTPS 接口地址。")
        }
        #if DEBUG
        let allowsLocalDevHTTP = url.scheme == "http" && (url.host == "127.0.0.1" || url.host == "localhost")
        #else
        let allowsLocalDevHTTP = false
        #endif
        guard url.scheme == "https" || allowsLocalDevHTTP else {
            throw SharePoolServiceError.message("分享服务需要 HTTPS；本地调试仅允许 localhost/127.0.0.1。")
        }
        return url
    }

    private func storedToken(for url: URL) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "WatchAndRead.SharePool.Session",
            kSecAttrAccount as String: url.absoluteString,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func saveToken(_ token: String, for url: URL) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "WatchAndRead.SharePool.Session",
            kSecAttrAccount as String: url.absoluteString]
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else {
                throw SharePoolServiceError.message("无法保存分享身份，请解锁设备后重试。")
            }
        } else if status != errSecSuccess {
            throw SharePoolServiceError.message("无法保存分享身份，请稍后重试。")
        }
    }

    private func token() async throws -> String {
        let base = try baseURL()
        if let stored = storedToken(for: base) { return stored }
        if let sessionTask { return try await sessionTask.value }
        let task = Task<String, Error> {
            struct Session: Decodable { let token: String }
            let session: Session = try await self.perform("v1/session", method: "POST", bearer: nil, body: nil)
            try self.saveToken(session.token, for: base)
            return session.token
        }
        sessionTask = task
        defer { sessionTask = nil }
        return try await task.value
    }

    private func perform<T: Decodable & Sendable>(_ path: String, method: String = "GET",
        bearer: String?, body: Data?, query: [URLQueryItem] = []) async throws -> T {
        guard var components = URLComponents(url: try baseURL().appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw SharePoolServiceError.message("接口地址无效")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SharePoolServiceError.message("接口地址无效") }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SharePoolServiceError.message("分享服务未响应") }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.detail
            throw SharePoolServiceError.http(http.statusCode, detail ?? "请求未完成（\(http.statusCode)），请稍后重试。")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: data)
    }

    func shares() async throws -> [SharePoolItem] {
        struct Page: Decodable, Sendable { let items: [RemoteSharePage] }
        let bearer = try await token()
        let page: Page = try await perform("v1/shares", bearer: bearer, body: nil)
        return page.items.map(\.localItem)
    }

    func allShareIDs() async throws -> [UUID] {
        struct Page: Decodable, Sendable { let items: [UUID]; let nextBefore: Int? }
        let bearer = try await token()
        var result: [UUID] = [], known: Set<UUID> = []
        var before: Int?
        repeat {
            try Task.checkCancellation()
            let query = before.map { [URLQueryItem(name: "before", value: String($0))] } ?? []
            let page: Page = try await perform("v1/shares/ids", bearer: bearer, body: nil, query: query)
            result += page.items.filter { known.insert($0).inserted }
            if let next = page.nextBefore, let old = before, next >= old {
                throw SharePoolServiceError.message("分享池分页异常，请重新打开书页。")
            }
            before = page.nextBefore
        } while before != nil
        return result
    }

    func page(_ id: UUID) async throws -> SharePoolItem {
        let bearer = try await token()
        let page: RemoteSharePage = try await perform("v1/shares/\(id.uuidString)", bearer: bearer, body: nil)
        return page.localItem
    }

    func setLike(_ id: UUID, liked: Bool) async throws -> SharePoolLikeState {
        struct Payload: Encodable { let liked: Bool }
        let bearer = try await token()
        return try await perform("v1/shares/\(id.uuidString)/like", method: "PUT", bearer: bearer,
            body: JSONEncoder().encode(Payload(liked: liked)))
    }

    func publish(_ item: SharePoolItem, userName: String) async throws -> SharePoolItem {
        struct Payload: Encodable {
            let id: UUID, userName: String, novel: String, idea: String
            let quoteText: String, chapterTitle: String, author: String, themeName: String
        }
        let body = try JSONEncoder().encode(Payload(id: item.id, userName: userName, novel: item.title,
            idea: item.userReflection, quoteText: item.quoteText, chapterTitle: item.chapterTitle,
            author: item.author, themeName: item.themeName))
        let bearer = try await token()
        let page: RemoteSharePage = try await perform("v1/shares", method: "POST", bearer: bearer, body: body)
        return page.localItem
    }

    func comments(for share: UUID, before: Int? = nil) async throws -> SharePoolCommentPage {
        let bearer = try await token()
        return try await perform("v1/shares/\(share.uuidString)/comments", bearer: bearer, body: nil,
            query: before.map { [URLQueryItem(name: "before", value: String($0))] } ?? [])
    }

    func comment(on share: UUID, requestID: UUID, name: String, content: String, parentID: Int?) async throws -> SharePoolComment {
        struct Payload: Encodable { let id: UUID, userName: String, content: String; let parentID: Int? }
        let body = try JSONEncoder().encode(Payload(id: requestID, userName: name, content: content, parentID: parentID))
        let bearer = try await token()
        return try await perform("v1/shares/\(share.uuidString)/comments", method: "POST", bearer: bearer, body: body)
    }

    func delete(_ comment: Int, on share: UUID) async throws {
        struct Result: Decodable, Sendable { let deleted: Bool }
        let bearer = try await token()
        let _: Result = try await perform("v1/shares/\(share.uuidString)/comments/\(comment)", method: "DELETE", bearer: bearer, body: nil)
    }
}
