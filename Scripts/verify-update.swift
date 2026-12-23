import CryptoKit
import Foundation

// Confirm the key embedded in the app validates the ZIP and the enclosure targets this exact release.
func verify(_ directory: URL) throws -> Bool {
    let data = try Data(contentsOf: URL(fileURLWithPath: "Scripts/Info.plist"))
    let raw = try PropertyListSerialization.propertyList(from: data, format: nil)
    let xml = try XMLDocument(
        contentsOf: directory.appendingPathComponent("appcast.xml"), options: [.nodeLoadExternalEntitiesNever])
    guard let info = raw as? [String: Any], let key = info["SUPublicEDKey"] as? String,
        let keyBytes = Data(base64Encoded: key),
        let version = info["CFBundleShortVersionString"] as? String,
        let channel = xml.rootElement()?.elements(forName: "channel").first,
        let item = channel.elements(forName: "item").first,
        let link = item.elements(forName: "enclosure").first,
        let signature = link.attributes?.first(where: { $0.localName == "edSignature" })?.stringValue,
        let bytes = Data(base64Encoded: signature)
    else { return false }
    for (element, name, field) in [
        (channel, "bundleIdentifier", "CFBundleIdentifier"), (item, "version", "CFBundleVersion"),
        (item, "shortVersionString", "CFBundleShortVersionString"),
        (item, "minimumSystemVersion", "LSMinimumSystemVersion"),
    ] {
        guard let value = info[field] as? String,
            element.children?.first(where: { $0.localName == name })?.stringValue == value
        else { return false }
    }
    let name = "Kiri-\(version)-macOS-arm64.zip"
    let zip = try Data(contentsOf: directory.appendingPathComponent(name))
    guard
        link.attribute(forName: "url")?.stringValue
            == "https://github.com/uekann/Kiri/releases/download/v\(version)/\(name)",
        link.attribute(forName: "length")?.stringValue == String(zip.count)
    else { return false }
    return try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes).isValidSignature(bytes, for: zip)
}
guard try verify(URL(fileURLWithPath: CommandLine.arguments[1])) else {
    FileHandle.standardError.write(Data("配布ファイルの署名かバージョン情報が一致しません。\n".utf8))
    exit(1)
}
print("配布ファイルの署名とバージョンを確認しました。")
