import AppKit
import os

/// The parts of a Reopen Apple Event that tell whether someone opened the app again or macOS sent it while starting
/// StableBar, as for a login item.
struct ReopenEvent: Equatable, Sendable {
    var senderPID: pid_t?
    /// The event says it opens StableBar as a login item.
    var loginItem: Bool

    init?(_ event: NSAppleEventDescriptor) {
        self.init(eventClass: event.eventClass, eventID: event.eventID, parameter: event.paramDescriptor(forKeyword:),
                  attribute: event.attributeDescriptor(forKeyword:))
    }

    /// The Apple Event Manager adds the sender's pid only to an event it delivers, so tests pass attributes this way.
    init?(eventClass: AEEventClass, eventID: AEEventID, parameter: (AEKeyword) -> NSAppleEventDescriptor? = { _ in nil },
          attribute: (AEKeyword) -> NSAppleEventDescriptor? = { _ in nil }) {
        guard eventClass == AEEventClass(kCoreEventClass), eventID == AEEventID(kAEReopenApplication) else { return nil }
        let pid = attribute(AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        senderPID = pid > 0 ? pid : nil
        // NSAppleEventDescriptor coerces any other type into a made-up code, so only an enumerated one is read.
        let property = parameter(AEKeyword(keyAEPropData))
        loginItem = property?.descriptorType == DescType(typeEnumerated)
            && property?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

/// Decides whether a reopen opens Settings. Opening the running app again does, but a reopen that arrives while
/// StableBar starts, with no click or key press just before it, comes from macOS or another tool opening it at login.
enum StartupReopen {
    enum Verdict: Equatable { case open, ignore, wait }

    /// How long after launch a reopen can still belong to starting up: login items can take a while to open.
    static let startup: TimeInterval = 120
    /// How soon before a reopen a click or key press still makes it someone's: Finder, Spotlight and `open` send it
    /// well within this.
    static let input: TimeInterval = 2
    /// macOS counts a click up to about half a second after the app it opens hears of it, so a reopen during startup
    /// waits this long for one.
    static let settle: TimeInterval = 1.5
    static let poll: Duration = .milliseconds(200)

    static let logger = Logger(subsystem: "org.stablebar.app", category: "reopen")

    /// `sinceLaunch` is measured when the reopen arrives and `waited` since then; `sinceInput` is read only during
    /// startup. Input from before launch, such as the password typed to log in, doesn't count.
    static func verdict(_ event: ReopenEvent?, senderID: String?, sinceLaunch: TimeInterval, waited: TimeInterval,
                        sinceInput: () -> TimeInterval) -> Verdict {
        if event?.loginItem == true || senderID == "com.apple.loginwindow" { return .ignore }
        if sinceLaunch >= startup { return .open }
        let beforeReopen = sinceInput() - waited
        if beforeReopen <= input, beforeReopen < sinceLaunch { return .open }
        return waited < settle ? .wait : .ignore
    }

    /// Called from `applicationShouldHandleReopen`, while AppKit still handles the Reopen Apple Event.
    @MainActor
    static func handle(event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent,
                       open: @escaping @MainActor () -> Void) {
        let reopen = event.flatMap(ReopenEvent.init)
        let sender = reopen?.senderPID.flatMap(NSRunningApplication.init(processIdentifier:))
        let senderID = sender?.bundleIdentifier
        let from = sender?.localizedName ?? reopen?.senderPID.map { KernelProcess(pid: $0)?.name ?? "pid \($0)" } ?? "unknown"
        let sinceLaunch = Date().timeIntervalSince(KernelProcess(pid: getpid())?.started ?? .distantPast)
        let arrived = Date()
        Task { @MainActor in
            while true {
                let waited = Date().timeIntervalSince(arrived)
                var sinceInput: TimeInterval?
                let verdict = verdict(reopen, senderID: senderID, sinceLaunch: sinceLaunch, waited: waited) {
                    sinceInput = secondsSinceInput()
                    return sinceInput!
                }
                if verdict == .wait {
                    try? await Task.sleep(for: poll)
                    continue
                }
                let input = sinceInput.map { String(format: ", last click or key %.1f s before it", $0 - waited) } ?? ""
                logger.notice("""
                    Reopen from \(from, privacy: .public)\(reopen?.loginItem == true ? " as a login item" : "", privacy: .public) \
                    \(Int(sinceLaunch)) s after launch\(input, privacy: .public): \
                    \(verdict == .open ? "opens Settings" : "ignored", privacy: .public)
                    """)
                if verdict == .open { open() }
                return
            }
        }
    }

    /// Mouse moves don't count: someone waiting for login to finish moves the pointer without opening anything.
    private static func secondsSinceInput() -> TimeInterval {
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }
}
