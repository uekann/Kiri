import AppKit
import Security

struct Forecast: Equatable {
    struct Day: Equatable {
        let date: Date
        let code: Int
        let temperature: Int
        var symbol: String {
            switch code {
            case 0: return "sun.max.fill"
            case 1, 2: return "cloud.sun.fill"
            case 3: return "cloud.fill"
            case 45, 48: return "cloud.fog.fill"
            case 71...77, 85, 86: return "snowflake"
            case 95...99: return "cloud.bolt.rain.fill"
            default: return "cloud.rain.fill"
            }
        }
    }
    let city: String
    let days: [Day]
    static func parse(_ data: Data, city: String) throws -> Self {
        struct Result: Decodable {
            struct Daily: Decodable {
                let time: [String]
                let weather_code: [Int]
                let temperature_2m_max: [Double]
            }
            struct Current: Decodable {
                let temperature_2m: Double
                let weather_code: Int
            }
            let current: Current
            let daily: Daily
        }
        let r = try JSONDecoder().decode(Result.self, from: data)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let days = r.daily.time.indices.prefix(7).compactMap { i -> Day? in
            guard r.daily.weather_code.indices.contains(i), r.daily.temperature_2m_max.indices.contains(i),
                let date = f.date(from: r.daily.time[i])
            else { return nil }
            return Day(
                date: date, code: i == 0 ? r.current.weather_code : r.daily.weather_code[i],
                temperature: Int((i == 0 ? r.current.temperature_2m : r.daily.temperature_2m_max[i]).rounded()))
        }
        guard !days.isEmpty else { throw KiriError("天気のデータがありません") }
        return Forecast(city: city, days: days)
    }
}
struct Place: Decodable, Identifiable {
    var id: Int
    var name: String
    var latitude: Double
    var longitude: Double
    var admin1: String?
    var country: String?
    var description: String { [name, admin1, country].compactMap { $0 }.joined(separator: " · ") }
}
enum Secrets {
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.kiri.desktop",
            kSecAttrAccount as String: account,
        ]
    }
    static func save(_ key: String, for kind: Kind) throws {
        try save(key, account: kind.rawValue)
    }
    static func save(_ key: String, account: String) throws {
        let q = query(account)
        let result: OSStatus
        if key.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            result = status == errSecItemNotFound ? errSecSuccess : status
        } else {
            let fields = [kSecValueData as String: Data(key.utf8)]
            let status = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
            result = status == errSecItemNotFound ? SecItemAdd(q.merging(fields) { $1 } as CFDictionary, nil) : status
        }
        guard result == errSecSuccess else { throw KiriError("キーチェーンに保存できませんでした（\(result)）。") }
    }
    static func read(_ kind: Kind) throws -> String {
        try read(account: kind.rawValue)
    }
    static func read(account: String) throws -> String {
        var q = query(account)
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
            let data = value as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty
        else {
            throw KiriError("連携でトークンを設定してください")
        }
        return token
    }
}
final class API: NSObject, URLSessionTaskDelegate {
    static let shared = API()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
    func calendar(_ url: URL, previousETag: String?) async throws -> (Data?, String?) {
        var request = URLRequest(url: url)
        if let previousETag { request.setValue(previousETag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw KiriError("Google カレンダーに接続できませんでした。") }
        if http.statusCode == 304 { return (nil, previousETag) }
        guard http.statusCode == 200, data.count <= 32 * 1024 * 1024 else {
            throw KiriError("Google カレンダーの共有用アドレスをご確認ください。")
        }
        return (data, http.value(forHTTPHeaderField: "ETag"))
    }
    func fetch(_ url: URL, auth: String? = nil) async throws -> Data {
        var req = URLRequest(url: url)
        if let auth { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        let (data, res) = try await session.data(for: req, delegate: self)
        let status = (res as? HTTPURLResponse)?.statusCode ?? -1
        switch status {
        case 200: return data
        case 401, 403: throw KiriError("トークンと権限をご確認ください")
        case 429: throw KiriError("取得制限中です。後で再試行します")
        default: throw KiriError("取得できませんでした（\(status)）")
        }
    }
    func weather(_ settings: Preferences) async throws -> Forecast {
        let url = URL(
            string:
                "https://api.open-meteo.com/v1/forecast?latitude=\(settings.latitude)&longitude=\(settings.longitude)&current=temperature_2m,weather_code&daily=temperature_2m_max,weather_code&timezone=auto&forecast_days=7"
        )!
        return try Forecast.parse(try await fetch(url), city: settings.city)
    }
    func find(_ city: String) async throws -> [Place] {
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [
            URLQueryItem(name: "name", value: city), URLQueryItem(name: "language", value: "ja"),
            URLQueryItem(name: "count", value: "5"),
        ]
        struct Results: Decodable { let results: [Place]? }
        let data = try await fetch(url.url!)
        return try JSONDecoder().decode(Results.self, from: data).results ?? []
    }
    static func valid(_ channel: String, for kind: Kind) -> Bool {
        let pattern = kind == .slack ? "^[CGD][A-Z0-9]{5,19}$" : "^[0-9]{10,22}$"
        return channel.range(of: pattern, options: .regularExpression) != nil
    }
    func messages(_ kind: Kind, channel: String, override: String? = nil) async throws -> [Entry] {
        guard Self.valid(channel, for: kind) else { throw KiriError("連携でチャンネルを指定してください") }
        let key = try override ?? Secrets.read(kind)
        if kind == .slack {
            let url = URL(string: "https://slack.com/api/conversations.history?channel=\(channel)&limit=6")!
            return try Self.slack(try await fetch(url, auth: "Bearer " + key))
        }
        let url = URL(string: "https://discord.com/api/v10/channels/\(channel)/messages?limit=6")!
        return try Self.discord(try await fetch(url, auth: "Bot " + key))
    }
    static func slack(_ data: Data) throws -> [Entry] {
        struct History: Decodable {
            struct Message: Decodable {
                let text: String?
                let username: String?
                let ts: String?
            }
            let ok: Bool
            let messages: [Message]?
            let error: String?
        }
        let r = try JSONDecoder().decode(History.self, from: data)
        guard r.ok else { throw KiriError("Slack · " + (r.error ?? "権限をご確認ください")) }
        return (r.messages ?? []).map { m in
            let title = (m.text ?? "").singleLine
            return Entry(
                title: title.isEmpty ? "添付ファイルなど" : String(title.prefix(200)), detail: m.username ?? "",
                date: Double(m.ts ?? "").map(Date.init(timeIntervalSince1970:)))
        }
    }
    static func discord(_ data: Data) throws -> [Entry] {
        struct Message: Decodable {
            struct Author: Decodable { let username: String }
            let content: String
            let author: Author
            let timestamp: String
        }
        return try JSONDecoder().decode([Message].self, from: data).map { m in
            let text = m.content.singleLine
            return Entry(
                title: text.isEmpty ? "添付ファイルまたは本文の閲覧制限" : String(text.prefix(200)),
                detail: m.author.username, date: CodexReader.iso.date(from: m.timestamp))
        }
    }
}
