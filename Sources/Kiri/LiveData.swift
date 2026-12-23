import AppKit
import Combine

struct Snapshot {
    var now = Date()
    var gauges: [Kind: Gauge] = [:]
    var power = Power()
    var speed: Throughput?
    var tracks: [Kind: Track] = [:]
    var codex = CodexSnapshot()
    var weather: Forecast?
    var entries: [Kind: [Entry]] = [:]
    var messages: [Kind: String] = [:]
    var allowances = [Kind: [Allowance]]()
    var badges = [Kind: String]()
    var chatStates = [Kind: ChatState]()
    func chatPlaceholder(_ kind: Kind) -> String {
        (chatStates[kind] ?? .local(.idle)).placeholder(
            badge: badges[kind], error: messages[kind], loaded: entries[kind] != nil)
    }
    var city = ""
    func track(_ kind: Kind) -> Track? {
        if kind != .playing { return tracks[kind] }
        if let system = tracks[.playing] { return system }
        return tracks.values.sorted {
            if $0.playing != $1.playing { return $0.playing }
            return $0.updated > $1.updated
        }.first
    }
}
enum Job: CaseIterable {
    case minute, metrics, power, disk, calendar, codex, mail, slack, discord, weather, music, spotify
    case claudeSessions, claudeLimits, gravitySessions, gravityLimits
    var kinds: Set<Kind> {
        switch self {
        case .minute: return [.clock, .month, .limits, .agenda, .claudeLimits, .gravityLimits]
        case .metrics: return [.network, .cpu, .memory, .system]
        case .power: return [.battery]
        case .disk: return [.disk, .system]
        case .calendar: return [.agenda]
        case .codex: return [.sessions, .limits]
        case .claudeSessions: return [.claudeSessions]
        case .gravitySessions: return [.gravitySessions]
        case .claudeLimits: return [.claudeLimits]
        case .gravityLimits: return [.gravityLimits]
        case .mail: return [.mail]
        case .slack: return [.slack]
        case .discord: return [.discord]
        case .weather: return [.weather]
        case .music: return [.playing, .music]
        case .spotify: return [.playing, .spotify]
        }
    }
    func interval(saving: Bool) -> TimeInterval {
        switch self {
        case .minute: return 60
        case .metrics: return saving ? 30 : 6
        case .power: return saving ? 120 : 60
        case .disk: return saving ? 600 : 180
        case .calendar: return saving ? 1800 : 600
        case .gravityLimits: return saving ? 1800 : 900
        case .claudeSessions, .claudeLimits, .gravitySessions: return saving ? 240 : 90
        case .codex: return saving ? 180 : 60
        case .mail, .slack, .discord: return saving ? 600 : 180
        case .weather: return saving ? 3600 : 1800
        case .music, .spotify: return saving ? 900 : 300
        }
    }
}
/// One deadline timer for every display. Discard late results after a source change.
final class LiveData {
    var snapshot = Snapshot()
    let changed = PassthroughSubject<Set<Kind>, Never>()
    let calendar = GoogleCalendar()
    let local = LocalMessages()
    private var monitored = Set<Kind>()
    private var forceCalendar = false
    private let cliQueue = DispatchQueue(label: "Kiri.usage", qos: .utility)
    private var loadingAgents = Set<Job>()
    let playback = Playback()
    private var observers = Set<AnyCancellable>()
    private var options = Preferences()
    private var visible = Set<Kind>()
    private var timer: Timer?
    private var next = [Job: Date]()
    private var tasks = [Job: Task<Void, Never>]()
    private var metrics = Metrics()
    private let worker = DispatchQueue(label: "Kiri.codex", qos: .utility)
    private var reader = CodexReader()
    private var version = 0
    private var firstSample = true
    private var initial = true
    private let diagnostics = ProcessInfo.processInfo.environment["KIRI_DIAGNOSTICS"] == "1"
    private func log(_ value: String) {
        if diagnostics { FileHandle.standardError.write(Data((value + "\n").utf8)) }
    }
    private(set) var saving = false
    var scheduled: Bool { timer?.isValid == true }

    init() {
        playback.onTrack = { [weak self] track in
            guard let self, self.options.useSystemMedia != false else { return }
            let last = self.snapshot.tracks[.playing]
            guard
                last?.title != track?.title || last?.artist != track?.artist || last?.playing != track?.playing
                    || last?.source != track?.source || last?.player != track?.player
            else { return }
            self.log("Playback metadata received \(track != nil)")
            self.snapshot.tracks[.playing] = track
            if let track, track.source != .playing {
                self.snapshot.tracks[track.source] = track
            } else if track == nil, let source = last?.source {
                self.snapshot.tracks[source] = nil
            }
            self.changed.send([.playing, .spotify, .music])
        }
        for (name, source) in [
            ("com.spotify.client.PlaybackStateChanged", Kind.spotify), ("com.apple.Music.playerInfo", Kind.music),
        ] {
            DistributedNotificationCenter.default().publisher(for: Notification.Name(name)).receive(on: RunLoop.main)
                .sink { [weak self] note in
                    guard let self else { return }
                    self.snapshot.tracks[source] = Track.notification(note, source: source)
                    self.snapshot.messages[source] = nil
                    self.changed.send([source, .playing])
                }.store(in: &observers)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didLaunchApplicationNotification))
            .receive(on: RunLoop.main).sink { [weak self] note in
                guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                else { return }
                if app.bundleIdentifier == "com.apple.notificationcenterui", !self.monitored.isEmpty {
                    self.refreshChat(force: true)
                }
                for (kind, job) in [(Kind.spotify, Job.spotify), (.music, .music)]
                where app.bundleIdentifier == Automation.bundle(kind) {
                    self.snapshot.tracks[kind] = nil
                    if self.snapshot.tracks[.playing]?.source == kind { self.snapshot.tracks[.playing] = nil }
                    self.changed.send(job.kinds)
                    self.next[job] = .distantPast
                    self.tick()
                }
            }.store(in: &observers)
        local.received = { [weak self] banners, badges, targets in
            guard let self else { return }
            let now = Date()
            self.snapshot.now = now
            for kind in targets where self.options.mode(kind) == .local {
                let previous = self.snapshot.entries[kind]
                var entries = (previous ?? []).filter { now.timeIntervalSince($0.date ?? .distantPast) < 3600 }
                for banner in banners where banner.kind == kind { entries = banner.inserting(into: entries, at: now) }
                if previous != entries || self.snapshot.badges[kind] != badges[kind] {
                    self.snapshot.entries[kind] = entries
                    self.snapshot.badges[kind] = badges[kind]
                    self.snapshot.messages[kind] = nil
                    self.changed.send([kind])
                }
            }
        }
        NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main).sink { [weak self] _ in
                self?.next.removeAll()
                self?.tick()
            }.store(in: &observers)
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                self?.next[.power] = .distantPast
                self?.tick()
            }.store(in: &observers)
    }
    func recheckNotifications() {
        // Settings must also work before either widget has been placed.
        if monitored.isEmpty { local.checkAuthorization() }
        refreshChat(force: true)
    }

    // Permission and delivery are separate. A widget can render the actual state before the first AX read,
    // even when no app has posted a banner and the Dock has no badge.
    private func refreshChat(force: Bool) {
        let oldTargets = local.targets
        local.listen(monitored, force: force)
        for kind in oldTargets.symmetricDifference(local.targets) {
            next[kind == .slack ? .slack : .discord] = nil
        }
        for kind in [Kind.slack, .discord] {
            let state = ChatState(kind, options: options, monitor: local.state)
            let noAccess = options.mode(kind) == .local && !local.targets.contains(kind)
            let stale = noAccess && (snapshot.entries[kind] != nil || snapshot.badges[kind] != nil)
            guard snapshot.chatStates[kind] != state || stale else { continue }
            if noAccess {
                snapshot.entries[kind] = nil
                snapshot.badges[kind] = nil
                snapshot.messages[kind] = nil
            }
            snapshot.chatStates[kind] = state
            changed.send([kind])
        }
    }

    func update(_ kinds: Set<Kind>, options new: Preferences, force: Bool = false, placed: Set<Kind> = []) {
        monitored = kinds.union(placed).intersection([.slack, .discord]).filter { new.mode($0) == .local }
        let before = local.targets
        if force { forceCalendar = true }
        if initial || new != options || force {
            version += 1
            initial = false
            for job in tasks.keys { next[job] = nil }
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
            if force { next.removeAll() }
            // Changing one account should not trigger requests for all other services.
            for job in Job.allCases {
                let refresh: Bool
                switch job {
                case .weather:
                    refresh =
                        new.latitude != options.latitude || new.longitude != options.longitude
                        || new.city != options.city || new.forecast != options.forecast || snapshot.weather == nil
                    if refresh { snapshot.weather = nil }
                case .calendar:
                    refresh = new.googleCalendars != options.googleCalendars || snapshot.entries[.agenda] == nil
                case .mail: refresh = new.gmailID != options.gmailID || snapshot.entries[.mail] == nil
                case .slack: refresh = new.slack != options.slack || new.mode(.slack) != options.mode(.slack)
                case .discord:
                    refresh = new.discord != options.discord || new.mode(.discord) != options.mode(.discord)
                case .music, .spotify: refresh = new.playerAccess != options.playerAccess
                default: refresh = new.energy != options.energy || job == .codex
                }
                if refresh || force {
                    next[job] = nil
                    if job == .minute { continue }
                    for kind in job.kinds {
                        if [.slack, .discord].contains(kind), new.mode(kind) == .local && !refresh { continue }
                        snapshot.badges[kind] = nil
                        snapshot.entries[kind] = nil
                        snapshot.messages[kind] = nil
                    }
                }
            }
            snapshot.city = new.city
            options = new
            changed.send(Set(Kind.allCases))
            refreshChat(force: force)
        } else {
            refreshChat(force: false)
            if kinds == visible && before == local.targets { return }
        }
        if visible.isEmpty && !kinds.isEmpty {
            next[.minute] = .distantPast
            next[.metrics] = .distantPast
            next[.power] = .distantPast
            metrics = Metrics()
            firstSample = true
        }
        if !kinds.subtracting(visible).isDisjoint(with: Job.minute.kinds) {
            next[.minute] = .distantPast
        }
        if !visible.contains(.limits) && kinds.contains(.limits) { next[.codex] = .distantPast }
        if !kinds.subtracting(visible).isDisjoint(with: Job.metrics.kinds) {
            next[.metrics] = .distantPast
            firstSample = true
        }
        visible = kinds
        let listen = new.useSystemMedia != false && !kinds.isDisjoint(with: [.playing, .spotify, .music])
        playback.setEnabled(listen)
        log("Active widgets \(kinds.count), media listener \(listen)")
        if !listen { snapshot.tracks[.playing] = nil }
        for job in Array(tasks.keys) where job.kinds.isDisjoint(with: kinds) {
            tasks.removeValue(forKey: job)?.cancel()
            next[job] = nil
        }
        tick()
    }
    private func needed(_ job: Job) -> Bool {
        if job == .power && options.energy == .auto
            && !visible.isSubset(of: [.clock, .month, .playing, .music, .spotify])
        {
            return true
        }
        if job.kinds.isDisjoint(with: visible) { return false }
        switch job {
        case .music, .spotify: return options.playerAccess
        case .weather: return options.forecast
        case .calendar: return options.googleCalendars?.contains(where: { $0.enabled }) == true
        case .mail: return options.gmailID != nil
        case .slack, .discord:
            let kind: Kind = job == .slack ? .slack : .discord
            switch options.mode(kind) {
            case .off: return false
            case .api: return !(kind == .slack ? options.slack : options.discord).isEmpty
            case .local: return true
            }
        default: return true
        }
    }
    private func tick() {
        timer?.invalidate()
        timer = nil
        guard !visible.isEmpty else {
            log("Timer stopped")
            return
        }
        let now = Date()
        let old = snapshot.now
        snapshot.now = now
        if (next[.power] ?? .distantPast) <= now {
            snapshot.power = Power.read()
            saving = options.energy.conserving(
                battery: snapshot.power.onBattery, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            next[.power] = now.addingTimeInterval(Job.power.interval(saving: saving))
            changed.send([.battery])
        }
        var deadline: Date?
        var sampledChat = false
        for job in Job.allCases where needed(job) {
            if (next[job] ?? .distantPast) <= now {
                next[job] = now.addingTimeInterval(job.interval(saving: saving))
                switch job {
                case .minute:
                    next[job] = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / 60) + 1) * 60 + 0.025)
                    changed.send(
                        Calendar.current.isDate(old, inSameDayAs: now) ? job.kinds.subtracting([.month]) : job.kinds)
                case .metrics:
                    if !visible.isDisjoint(with: [.system, .cpu]) { snapshot.gauges[.cpu] = metrics.cpu() }
                    if !visible.isDisjoint(with: [.system, .memory]) { snapshot.gauges[.memory] = Metrics.memory() }
                    if visible.contains(.network) { snapshot.speed = metrics.network() }
                    if firstSample {
                        firstSample = false
                        next[job] = now.addingTimeInterval(1.3)
                    }
                    changed.send(job.kinds)
                case .power: break
                case .disk:
                    snapshot.gauges[.disk] = Metrics.disk()
                    changed.send(job.kinds)
                case .codex: loadCodex()
                case .calendar: loadAgenda()
                case .music, .spotify: loadAutomation(job)
                case .mail: loadWeb(job)
                case .claudeSessions, .claudeLimits, .gravitySessions, .gravityLimits: loadAgent(job)
                case .weather: loadWeb(job)
                case .slack, .discord:
                    let kind: Kind = job == .slack ? .slack : .discord
                    if options.mode(kind) == .local {
                        if !sampledChat {
                            refreshChat(force: true)
                            sampledChat = true
                        }
                        next[job] = now.addingTimeInterval(saving ? 180 : 60)
                    } else {
                        loadWeb(job)
                    }
                }
            }
            if let due = next[job], due < deadline ?? .distantFuture { deadline = due }
        }
        guard let deadline else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in self?.tick() }
        timer.tolerance = next[.minute] == deadline ? 0.25 : min(6, max(0.1, deadline.timeIntervalSinceNow * 0.10))
        log("Next update in \(Int(deadline.timeIntervalSinceNow)) seconds")
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func loadCodex() {
        let limits = visible.contains(.limits)
        let stamp = version
        worker.async { [weak self] in
            guard let self else { return }
            let data = self.reader.read(limits: limits)
            DispatchQueue.main.async {
                guard self.version == stamp else { return }
                self.snapshot.codex = data
                self.changed.send(Job.codex.kinds)
            }
        }
    }
    private func loadAgenda() {
        guard tasks[.calendar] == nil else { return }
        let sources = options.googleCalendars ?? []
        let force = forceCalendar
        forceCalendar = false
        tasks[.calendar] = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let (entries, failed) = try await self.calendar.events(sources, force: force)
                guard !Task.isCancelled else { return }
                self.snapshot.entries[.agenda] = entries
                self.snapshot.messages[.agenda] = failed ? "一部の予定を更新できませんでした" : nil
            } catch {
                guard !Task.isCancelled else { return }
                self.snapshot.entries[.agenda] = []
                self.snapshot.messages[.agenda] = "Google に接続できませんでした"
            }
            self.tasks[.calendar] = nil
            self.changed.send([.agenda])
        }
    }
    func refreshClaude() {
        next[.claudeLimits] = .distantPast
        snapshot.allowances[.claudeLimits] = nil
        changed.send([.claudeLimits])
        tick()
    }
    private func loadAgent(_ job: Job) {
        guard let kind = job.kinds.first, loadingAgents.insert(job).inserted else { return }
        let queue = job == .gravityLimits ? cliQueue : worker
        queue.async { [weak self] in
            let result = Result { () -> ([Entry], [Allowance]) in
                switch job {
                case .claudeSessions: return (ClaudeReader().sessions(), [])
                case .gravitySessions: return (GravityReader().sessions(), [])
                case .claudeLimits: return ([], ClaudeReader().limits())
                case .gravityLimits: return ([], try GravityReader().limits())
                default: return ([], [])
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loadingAgents.remove(job)
                do {
                    let (entries, limits) = try result.get()
                    self.snapshot.entries[kind] = entries
                    self.snapshot.allowances[kind] = limits
                    self.snapshot.messages[kind] = nil
                } catch {
                    self.snapshot.allowances[kind] = nil
                    self.snapshot.messages[kind] = (error as? KiriError)?.errorDescription ?? "取得できませんでした"
                }
                self.changed.send([kind])
            }
        }
    }
    private func loadAutomation(_ job: Job) {
        let kind: Kind = job == .music ? .music : .spotify
        let stamp = version
        let begin = Date()
        Automation.queue.async { [weak self] in
            let result = Result { try Automation.nowPlaying(kind) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == stamp, (self.snapshot.tracks[kind]?.updated ?? .distantPast) < begin
                else { return }
                self.snapshot.messages[kind] = nil
                do {
                    self.snapshot.tracks[kind] = try result.get()
                } catch {
                    self.snapshot.entries[kind] = []
                    self.snapshot.messages[kind] = error.localizedDescription
                }
                self.changed.send(job.kinds)
            }
        }
    }
    private func loadWeb(_ job: Job) {
        guard tasks[job] == nil else { return }
        guard let kind = job.kinds.first else { return }
        let settings = options
        tasks[job] = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if kind == .weather {
                    let result = try await API.shared.weather(settings)
                    guard !Task.isCancelled else { return }
                    self.snapshot.weather = result
                } else if kind == .mail, let id = settings.gmailID {
                    let account = try await Task.detached(priority: .utility) { try GmailAccount.read(id: id) }.value
                    try Task.checkCancellation()
                    let messages = try await GmailInbox.recent(account)
                    try Task.checkCancellation()
                    self.snapshot.entries[kind] = messages
                } else {
                    let result = try await API.shared.messages(
                        kind, channel: kind == .slack ? settings.slack : settings.discord)
                    guard !Task.isCancelled else { return }
                    self.snapshot.entries[kind] = result
                }
                self.snapshot.messages[kind] = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.snapshot.messages[kind] = (error as? KiriError)?.errorDescription ?? "接続を確認してください"
                self.snapshot.entries[kind] = nil
            }
            self.tasks[job] = nil
            self.changed.send([kind])
        }
    }
}
