import AppKit
import ApplicationServices
import Combine

enum NoticeState: Equatable {
    case idle, needsPermission, waiting, limited

    var message: String {
        switch self {
        case .idle: return "Mac の通知を確認しています"
        case .needsPermission: return "この Kiri にアクセシビリティの許可が必要です"
        case .waiting: return "許可済み・新しい通知を待っています"
        case .limited: return "通知の監視を再試行中です"
        }
    }
}

enum ChatState: Equatable {
    case local(NoticeState)
    case off, apiMissing, api

    init(_ kind: Kind, options: Preferences, monitor: NoticeState) {
        switch options.mode(kind) {
        case .off: self = .off
        case .local: self = .local(monitor)
        case .api: self = (kind == .slack ? options.slack : options.discord).isEmpty ? .apiMissing : .api
        }
    }

    func placeholder(badge: String?, error: String?, loaded: Bool) -> String {
        switch self {
        case .local(let status):
            if status == .waiting || status == .limited, let badge { return "Dock のバッジ  " + badge }
            return status.message
        case .off: return "「連携」で取得をオフにしています"
        case .apiMissing: return "「連携」でチャンネル ID とトークンを設定してください"
        case .api: return error ?? (loaded ? "新着はありません" : "メッセージを取得しています")
        }
    }
}

/// A banner has to identify its application independently of the body of the message.
struct Banner {
    let kind: Kind
    let title: String
    let detail: String

    static func source(_ name: String) -> Kind? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "slack", "com.tinyspeck.slackmacgap": return .slack
        case "discord", "com.hnc.discord": return .discord
        default: return nil
        }
    }
    static func parse(labels: [String], lines: [String], targets: Set<Kind>) -> Self? {
        var kinds = Set(labels.compactMap(source))
        if kinds.isEmpty, let first = lines.first, let kind = source(first) { kinds.insert(kind) }
        guard kinds.count == 1, let kind = kinds.first, targets.contains(kind) else { return nil }
        var strings = lines.map(\.singleLine).filter { !$0.isEmpty }
        if strings.first.flatMap(source) == kind { strings.removeFirst() }
        guard let first = strings.first else { return nil }
        return Self(
            kind: kind, title: String(first.prefix(140)),
            detail: String(strings.dropFirst().joined(separator: " · ").prefix(220)))
    }
    static func parse(description: String, labels: [String], lines: [String], targets: Set<Kind>) -> Self? {
        let parts = description.components(separatedBy: CharacterSet(charactersIn: ",、\n")).map(\.singleLine)
        let label = parts.first ?? ""
        var text = lines.filter { !$0.singleLine.isEmpty }
        // Some versions only expose a comma-delimited description on the alert group.
        if text.isEmpty, source(label) != nil {
            text = Array(parts.dropFirst())
            if ["stacked", "スタック"].contains(text.last?.lowercased() ?? "") { text.removeLast() }
        }
        guard label.isEmpty || source(label) != nil || labels.contains(where: { source($0) != nil }) else {
            return nil
        }
        return parse(labels: labels + [label], lines: text, targets: targets)
    }
    func inserting(into old: [Entry], at now: Date) -> [Entry] {
        let current = old.filter { now.timeIntervalSince($0.date ?? .distantPast) < 3600 }
        if current.contains(where: {
            $0.title == title && $0.detail == detail && now.timeIntervalSince($0.date ?? .distantPast) < 60
        }) {
            return current
        }
        return [Entry(title: title, detail: detail, date: now)] + current.prefix(4)
    }
}

private enum MacNotices {
    static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result as? T
    }
    static func children(_ node: AXUIElement) -> [AXUIElement] {
        value(node, kAXChildrenAttribute) ?? []
    }
    static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        return app
    }
    static func badges(_ pid: pid_t, targets: Set<Kind>) -> [Kind: String] {
        var badges = [Kind: String]()
        for list in children(application(pid)) {
            for item in children(list).prefix(160) {
                guard let title: String = value(item, kAXTitleAttribute), let kind = Banner.source(title),
                    targets.contains(kind),
                    let label: String = value(item, "AXStatusLabel"), !label.isEmpty
                else { continue }
                badges[kind] = String(label.singleLine.prefix(24))
            }
        }
        return badges
    }
    static func banners(_ pid: pid_t, targets: Set<Kind>) -> [Banner] {
        let windows: [AXUIElement] = value(application(pid), kAXWindowsAttribute) ?? []
        var result = [Banner]()
        var budget = 70
        // The hosting window can be full-screen. Match the alert group, not the window's size.
        func visit(_ node: AXUIElement, depth: Int) {
            guard depth < 9, budget > 0 else { return }
            budget -= 1
            let subrole: String = value(node, kAXSubroleAttribute) ?? ""
            let role: String = value(node, kAXRoleAttribute) ?? ""
            if subrole.hasPrefix("AXNotificationCenterBanner") || subrole.hasPrefix("AXNotificationCenterAlert") {
                let description: String = value(node, kAXDescriptionAttribute) ?? ""
                let title: String = value(node, kAXTitleAttribute) ?? ""
                var labels = [title]
                var lines = [String]()
                func details(_ item: AXUIElement, level: Int) {
                    guard level < 4, budget > 0 else { return }
                    budget -= 1
                    let type: String = value(item, kAXRoleAttribute) ?? ""
                    switch type {
                    case kAXImageRole: labels.append(value(item, kAXDescriptionAttribute) ?? "")
                    case kAXStaticTextRole:
                        let text: String = value(item, kAXValueAttribute) ?? value(item, kAXTitleAttribute) ?? ""
                        let id: String = value(item, kAXIdentifierAttribute) ?? ""
                        if id.lowercased().contains("appname") { labels.append(text) } else { lines.append(text) }
                    case kAXGroupRole:
                        for child in children(item).prefix(8) { details(child, level: level + 1) }
                    default: break
                    }
                }
                for child in children(node).prefix(10) { details(child, level: 0) }
                if let banner = Banner.parse(description: description, labels: labels, lines: lines, targets: targets)
                {
                    result.append(banner)
                }
                return
            }
            guard [kAXWindowRole, kAXGroupRole, kAXScrollAreaRole, kAXListRole, kAXUnknownRole].contains(role) else {
                return
            }
            for child in children(node).prefix(16) where budget > 0 { visit(child, depth: depth + 1) }
        }
        for window in windows.prefix(8) { visit(window, depth: 0) }
        return result
    }
}

/// Receive creation events while a widget is placed. No polling loop or notification database access.
final class LocalMessages: ObservableObject {
    @Published private(set) var state: NoticeState = .idle
    private func report(_ new: NoticeState) {
        if state != new { state = new }
    }
    private let worker = DispatchQueue(label: "Kiri.banners", qos: .utility)
    private var observer: AXObserver?
    private var watching: pid_t?
    private var pending: DispatchWorkItem?
    private var busy = false
    private var again = false
    private(set) var targets = Set<Kind>()
    private var generation = 0
    var received: (([Banner], [Kind: String], Set<Kind>) -> Void)?
    static func pid(_ id: String) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier
    }
    static var trusted: Bool { AXIsProcessTrusted() }
    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    private func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        watching = nil
        pending?.cancel()
        pending = nil
        again = false
        generation += 1
    }
    deinit { stop() }
    func listen(_ kinds: Set<Kind>, force: Bool = false) {
        guard !kinds.isEmpty, Self.trusted else {
            if !targets.isEmpty { stop() }
            targets = []
            report(kinds.isEmpty ? .idle : .needsPermission)
            return
        }
        let pid = Self.pid("com.apple.notificationcenterui")
        if kinds == targets, pid == watching, state == .waiting {
            if force { schedule() }
            return
        }
        stop()
        targets = kinds
        var subscribed = false
        if let pid {
            var ax: AXObserver?
            let answer = AXObserverCreate(
                pid,
                { _, _, _, ptr in
                    guard let ptr else { return }
                    Unmanaged<LocalMessages>.fromOpaque(ptr).takeUnretainedValue().schedule()
                }, &ax)
            if answer == .success, let ax {
                observer = ax
                watching = pid
                let app = MacNotices.application(pid)
                for key in [
                    kAXWindowCreatedNotification, kAXCreatedNotification, "AXChildrenChanged",
                    kAXLayoutChangedNotification,
                ] {
                    let result = AXObserverAddNotification(
                        ax, app, key as CFString, Unmanaged.passUnretained(self).toOpaque())
                    if result == .success || result == .notificationAlreadyRegistered { subscribed = true }
                }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ax), .commonModes)
            }
        }
        report(subscribed ? .waiting : .limited)
        schedule()
    }
    private func schedule() {
        if busy {
            again = true
            return
        }
        guard pending == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.sample() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: item)
    }
    private func sample() {
        pending = nil
        guard !targets.isEmpty, Self.trusted else { return }
        busy = true
        let stamp = generation
        let kinds = targets
        let pid = watching
        let dock = Self.pid("com.apple.dock")
        worker.async { [weak self] in
            let banners = pid.map { MacNotices.banners($0, targets: kinds) } ?? []
            let badges = dock.map { MacNotices.badges($0, targets: kinds) } ?? [:]
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                if self.generation == stamp { self.received?(banners, badges, kinds) }
                if self.again {
                    self.again = false
                    self.schedule()
                }
            }
        }
    }
}
