import Foundation
import Network

/// Direct TLS to Google's IMAP service. Only a random Keychain reference is stored in the project.
struct GmailAccount {
    let address: String
    let password: String

    init(address: String, password: String) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = password.replacingOccurrences(of: " ", with: "")
        guard address.utf8.count <= 254,
            address.range(of: #"^[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}$"#, options: .regularExpression)
                != nil,
            !address.contains(where: { $0.isWhitespace })
        else { throw KiriError("Gmail のメールアドレスをご確認ください。") }
        guard password.utf8.count == 16, password.utf8.allSatisfy({ (97...122).contains($0) }) else {
            throw KiriError("Google が発行した16文字のアプリ パスワードを入力してください。")
        }
        self.address = address
        self.password = password
    }
    func save(id: UUID) throws {
        try Secrets.save(address + "\n" + password, account: "gmail." + id.uuidString)
    }
    static func remove(id: UUID) throws { try Secrets.save("", account: "gmail." + id.uuidString) }
    static func read(id: UUID) throws -> GmailAccount {
        guard let value = try? Secrets.read(account: "gmail." + id.uuidString) else {
            throw KiriError("「連携」で Gmail に再接続してください。")
        }
        let parts = value.components(separatedBy: "\n")
        guard parts.count == 2 else { throw KiriError("Gmail に再接続してください。") }
        return try GmailAccount(address: parts[0], password: parts[1])
    }
}

enum MailHeader {
    // RFC 2047 encoded words, including folded Japanese subjects and sender names.
    static func decoded(_ text: String) -> String {
        let pattern = #"=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?="#
        let source = text.replacingOccurrences(of: #"\?=\s+=\?"#, with: "?==?", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let input = source as NSString
        let result = NSMutableString(string: source)
        for match in regex.matches(in: source, range: NSRange(location: 0, length: input.length)).reversed() {
            let charset = input.substring(with: match.range(at: 1))
            let payload = input.substring(with: match.range(at: 3))
            let bytes: Data
            if input.substring(with: match.range(at: 2)).lowercased() == "b" {
                guard let data = Data(base64Encoded: payload) else { continue }
                bytes = data
            } else {
                let raw = Array(payload.utf8)
                var output = Data()
                var i = 0
                while i < raw.count {
                    if raw[i] == 61, i + 2 < raw.count,
                        let hex = UInt8(String(decoding: raw[i + 1...i + 2], as: UTF8.self), radix: 16)
                    {
                        output.append(hex)
                        i += 3
                    } else {
                        output.append(raw[i] == 95 ? 32 : raw[i])
                        i += 1
                    }
                }
                bytes = output
            }
            let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            guard cf != kCFStringEncodingInvalidId else { continue }
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let word = String(data: bytes, encoding: encoding) {
                result.replaceCharacters(in: match.range, with: word)
            }
        }
        return (result as String).singleLine
    }

    static func entry(_ bytes: Data, received: Date?) -> Entry {
        let raw = String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: #"\r?\n[ \t]+"#, with: " ", options: .regularExpression)
        var fields = [String: String]()
        for line in raw.components(separatedBy: "\r\n") {
            guard let split = line.firstIndex(of: ":") else { continue }
            let key = line[..<split].lowercased()
            fields[key] = String(line[line.index(after: split)...]).trimmingCharacters(in: .whitespaces)
        }
        let subject = decoded(fields["subject"] ?? "")
        let sender = decoded(fields["from"] ?? "")
        let displayName = sender.components(separatedBy: "<")[0].trimmingCharacters(
            in: CharacterSet(charactersIn: " \""))
        return Entry(
            title: subject.isEmpty ? "（件名なし）" : subject,
            detail: displayName.isEmpty ? sender : displayName, date: received)
    }
    static func received(_ line: String) -> Date? {
        guard let range = line.range(of: "INTERNALDATE \"", options: .caseInsensitive),
            let end = line[range.upperBound...].firstIndex(of: "\"")
        else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return format.date(from: String(line[range.upperBound..<end]).trimmingCharacters(in: .whitespaces))
    }
}

struct IMAPBuffer {
    private var data = Data()
    mutating func append(_ input: Data) throws {
        guard data.count + input.count <= 256 * 1024 else { throw KiriError("メールのヘッダーが大きすぎます。") }
        data.append(input)
    }
    mutating func line() -> String? {
        guard let range = data.range(of: Data([13, 10])) else { return nil }
        let result = String(decoding: data[..<range.lowerBound], as: UTF8.self)
        data.removeSubrange(data.startIndex..<range.upperBound)
        return result
    }
    mutating func literal(_ count: Int) -> Data? {
        guard data.count >= count else { return nil }
        let value = data.prefix(count)
        data.removeFirst(count)
        return Data(value)
    }
}

/// Keep the mailbox protocol independent of the TLS transport for replaying fragmented IMAP responses.
protocol GmailTransport {
    func receive() async throws -> Data
    func send(_ command: String) async throws
}

private final class GoogleIMAP: GmailTransport {
    private let connection = NWConnection(host: "imap.gmail.com", port: 993, using: .tls)
    private static let queue = DispatchQueue(label: "Kiri.Gmail", qos: .utility)

    func receive() async throws -> Data {
        try Task.checkCancellation()
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { data, _, _, _ in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: KiriError("Gmail との接続が切れました。"))
                }
            }
        }
        return data
    }
    func send(_ command: String) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: Data((command + "\r\n").utf8),
                completion: .contentProcessed { error in
                    if error != nil {
                        continuation.resume(throwing: KiriError("Gmail に接続できませんでした。"))
                    } else {
                        continuation.resume()
                    }
                })
        }
    }

    func recent(_ account: GmailAccount?) async throws -> [Entry] {
        let connection = self.connection
        let deadline = DispatchWorkItem { connection.cancel() }
        Self.queue.asyncAfter(deadline: .now() + 20, execute: deadline)
        connection.start(queue: Self.queue)
        defer {
            deadline.cancel()
            connection.cancel()
        }
        return try await withTaskCancellationHandler(
            operation: {
                let results = try await GmailInbox(transport: self).query(account)
                try? await send("D LOGOUT")
                return results
            }, onCancel: { connection.cancel() })
    }
}

final class GmailInbox {
    private let transport: GmailTransport
    private var buffer = IMAPBuffer()

    init(transport: GmailTransport) { self.transport = transport }
    static func recent(_ account: GmailAccount?) async throws -> [Entry] {
        try await GoogleIMAP().recent(account)
    }
    private func receive() async throws {
        try buffer.append(await transport.receive())
    }
    private func line() async throws -> String {
        while true {
            if let line = buffer.line() { return line }
            try await receive()
        }
    }
    static func fetchCommand(count: Int) -> String? {
        guard count > 0 else { return nil }
        return "C FETCH \(max(1, count - 5)):\(count) (INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])"
    }
    func query(_ account: GmailAccount?) async throws -> [Entry] {
        guard try await line().hasPrefix("* OK") else { throw KiriError("Gmail に接続できませんでした。") }
        guard let account else { return [] }  // TLS connectivity test without logging in
        try await transport.send("A LOGIN \"\(account.address)\" \"\(account.password)\"")
        while true {
            let response = try await line()
            if response.hasPrefix("A OK") { break }
            guard !response.hasPrefix("A ") else { throw KiriError("Gmail のアドレスとアプリ パスワードをご確認ください。") }
        }
        try await transport.send("B EXAMINE INBOX")
        var count: Int?
        while true {
            let response = try await line()
            if response.hasPrefix("B OK") { break }
            if response.hasPrefix("B ") { throw KiriError("受信トレイを開けません。IMAP の利用設定をご確認ください。") }
            let parts = response.split(separator: " ")
            if parts.count == 3, parts[0] == "*", parts[2] == "EXISTS" { count = Int(parts[1]) }
        }
        guard let count else { throw KiriError("受信トレイを読み取れませんでした。") }
        guard let command = Self.fetchCommand(count: count) else { return [] }
        try await transport.send(command)
        var results = [Entry]()
        while true {
            let response = try await line()
            if response.hasPrefix("C OK") { break }
            if response.hasPrefix("C ") { throw KiriError("メールの見出しを読み取れませんでした。") }
            guard response.hasPrefix("* "), response.contains(" FETCH "), response.hasSuffix("}"),
                let start = response.lastIndex(of: "{"),
                let length = Int(response[response.index(after: start)...].dropLast())
            else { continue }
            guard (0...131072).contains(length), results.count < 6 else { throw KiriError("メールの応答が大きすぎます。") }
            var bytes = buffer.literal(length)
            while bytes == nil {
                try await receive()
                bytes = buffer.literal(length)
            }
            let trailer = try await line()
            if let bytes {
                results.append(MailHeader.entry(bytes, received: MailHeader.received(response + " " + trailer)))
            }
        }
        return Array(results.reversed())
    }

}
