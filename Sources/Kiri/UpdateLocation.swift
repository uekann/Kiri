import AppKit
import Security

/// Sparkle needs the writable host (and relaunch target) even if macOS is running a read-only copy.
enum UpdateLocation {
    static var applicationDirectories: [URL] {
        FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
    }
    static func readOnly(_ path: URL) -> Bool {
        var fileSystem = statfs()
        guard statfs(path.path, &fileSystem) == 0 else { return true }
        return fileSystem.f_flags & UInt32(MNT_RDONLY) != 0
    }
    private static func validatedSignature(_ url: URL) -> Data? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
            SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
            let values = info as? [String: Any]
        else { return nil }
        return values[kSecCodeInfoUnique as String] as? Data
    }

    static func destination(
        running: Bundle = .main, directories: [URL] = applicationDirectories,
        isReadOnly: (URL) -> Bool = readOnly
    ) -> Bundle? {
        if !isReadOnly(running.bundleURL) { return running }
        guard let signature = validatedSignature(running.bundleURL), let identifier = running.bundleIdentifier
        else { return nil }
        var matches = [Bundle]()
        for directory in directories {
            let candidateURL = directory.appendingPathComponent(
                running.bundleURL.lastPathComponent, isDirectory: true)
            guard FileManager.default.fileExists(atPath: candidateURL.path), !isReadOnly(candidateURL),
                candidateURL.resolvingSymlinksInPath().deletingLastPathComponent().path
                    == directory.resolvingSymlinksInPath().path,
                let candidate = Bundle(url: candidateURL), candidate.bundleIdentifier == identifier,
                candidate.infoDictionary?["SUPublicEDKey"] as? String == running.infoDictionary?["SUPublicEDKey"]
                    as? String,
                validatedSignature(candidateURL) == signature
            else { continue }
            matches.append(candidate)
        }
        // Never guess which installation to replace if there are two identical copies.
        return matches.count == 1 ? matches[0] : nil
    }
}

/// When no installation is available, show version information only. Never install from this response.
enum ReleaseLookup {
    static let downloads = URL(string: "https://github.com/uekann/Kiri/releases/latest")!
    static func version(from data: Data) throws -> String {
        struct Release: Decodable {
            let tag_name: String
            let draft, prerelease: Bool
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease,
            release.tag_name.range(of: #"^v[0-9]+\.[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil
        else { throw KiriError("公開バージョンを確認できませんでした。") }
        return String(release.tag_name.dropFirst())
    }
    static func latest() async throws -> String {
        let url = URL(string: "https://api.github.com/repos/uekann/Kiri/releases/latest")!
        return try version(from: await API.shared.fetch(url))
    }
}
