import XCTest

@testable import Kiri

final class GmailTests: XCTestCase {
    func testHeaderOnlyReadAndAccountValidation() throws {
        let fake = try GmailAccount(address: "someone+widget@example.org", password: "abcd efgh ijkl mnop")
        XCTAssertEqual(fake.password.count, 16)
        XCTAssertThrowsError(try GmailAccount(address: "someone@example.org\r\nA LOGOUT", password: fake.password))
        XCTAssertThrowsError(try GmailAccount(address: fake.address, password: "test"))
        XCTAssertNil(GmailInbox.fetchCommand(count: 0))
        XCTAssertEqual(
            GmailInbox.fetchCommand(count: 2), "C FETCH 1:2 (INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])")
        XCTAssertEqual(
            GmailInbox.fetchCommand(count: 200),
            "C FETCH 195:200 (INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])")
        var options = Preferences()
        options.gmailID = UUID()
        let encoded = try JSONEncoder().encode(options)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(fake.password))
        XCTAssertTrue(Kind.mail.privateData)
    }
    func testFoldedJapaneseAndQuotedWords() throws {
        let encoded = Data("本日の".utf8).base64EncodedString()
        let data = Data(
            ("From: =?UTF-8?Q?Kiri_Team?= <test@example.org>\r\n"
                + "Subject: =?UTF-8?B?\(encoded)?=\r\n =?UTF-8?Q?=E4=BA=88=E5=AE=9A?=\r\n\r\n").utf8)
        let timestamp = try XCTUnwrap(
            MailHeader.received(
                #"* 5 FETCH (INTERNALDATE "24-Dec-2026 10:13:12 +0900" BODY[HEADER.FIELDS (FROM SUBJECT)] {128}"#))
        let result = MailHeader.entry(data, received: timestamp)
        XCTAssertEqual(result.title, "本日の予定")
        XCTAssertEqual(result.detail, "Kiri Team")
        XCTAssertEqual(ISO8601DateFormatter().string(from: timestamp), "2026-12-24T01:13:12Z")
        XCTAssertEqual(MailHeader.entry(Data(), received: nil).title, "（件名なし）")
    }
    func testSplitIMAPFramesAreReadByByteCount() throws {
        var parser = IMAPBuffer()
        let text = Data("Subject: お知らせ\r\n\r\n".utf8)
        try parser.append(Data("* 4 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT)] {\(text.count)}\r".utf8))
        XCTAssertNil(parser.line())
        try parser.append(Data([10]) + text.prefix(11))
        XCTAssertTrue(try XCTUnwrap(parser.line()).hasPrefix("* 4 FETCH"))
        XCTAssertNil(parser.literal(text.count))
        try parser.append(Data(text.dropFirst(11)) + Data(")\r\nC OK received\r\n".utf8))
        XCTAssertEqual(parser.literal(text.count), text)
        XCTAssertEqual(parser.line(), ")")
        XCTAssertEqual(parser.line(), "C OK received")
        XCTAssertThrowsError(try parser.append(Data(count: 300000)))
    }
    func testGoogleTLSEndpointWithoutAuthentication() async throws {
        guard ProcessInfo.processInfo.environment["KIRI_GMAIL_TEST"] == "1" else {
            throw XCTSkip("接続テストを有効にした場合のみ Google の IMAP サーバーに接続します。")
        }
        let result = try await GmailInbox.recent(nil)
        XCTAssertTrue(result.isEmpty)
    }
}

private final class MailTranscript: GmailTransport {
    private var response: Data
    var commands: [String] = []
    init(_ response: String) { self.response = Data(response.utf8) }
    func receive() async throws -> Data {
        guard !response.isEmpty else { throw KiriError("テストの応答が終了しました。") }
        let chunk = response.prefix(7)
        response.removeFirst(chunk.count)
        return Data(chunk)
    }
    func send(_ command: String) async throws { commands.append(String(command.prefix(7))) }
}

extension GmailTests {
    func testReadOnlyInboxSessionWithFragmentedLiterals() async throws {
        let account = try GmailAccount(address: "reader@example.org", password: "abcd efgh ijkl mnop")
        let header = "From: Kiri <sender@example.org>\r\nSubject: 朝のお知らせ\r\n\r\n"
        let second = "Subject: 最新\r\n\r\n"
        let server = MailTranscript(
            [
                "* OK IMAP ready", "* CAPABILITY IMAP4rev1", "A OK logged in",
                "* 2 EXISTS", "B OK [READ-ONLY] INBOX selected",
                "* 1 FETCH (INTERNALDATE \"24-Dec-2026 10:13:12 +0900\" BODY[HEADER.FIELDS (FROM SUBJECT)] {\(header.utf8.count)}",
                header + ")", "* 2 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT)] {\(second.utf8.count)}",
                second + " INTERNALDATE \"24-Dec-2026 10:14:12 +0900\")", "C OK done", "",
            ].joined(separator: "\r\n"))
        let entries = try await GmailInbox(transport: server).query(account)
        XCTAssertEqual(entries.map(\.title), ["最新", "朝のお知らせ"])
        XCTAssertEqual(entries.last?.detail, "Kiri")
        XCTAssertTrue(entries.allSatisfy { $0.date != nil })
        XCTAssertEqual(server.commands, ["A LOGIN", "B EXAMI", "C FETCH"])

        let denied = MailTranscript("* OK ready\r\nA NO [AUTHENTICATIONFAILED] invalid\r\n")
        do {
            _ = try await GmailInbox(transport: denied).query(account)
            XCTFail("認証失敗時には停止する必要があります。")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains(account.password))
            XCTAssertEqual(denied.commands, ["A LOGIN"])
        }
    }
}
