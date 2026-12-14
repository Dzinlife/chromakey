import Cocoa
import ApplicationServices
import Carbon
import Darwin

func lockInstance(at path: String) -> Int32 {
    let descriptor = open(path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else { return -1 }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); return -1 }
    return descriptor
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}
func text(_ element: AXUIElement, _ name: String) -> String {
    attribute(element, name) as? String ?? ""
}
func parseCode(_ value: String) -> String? {
    let code = value.filter { !$0.isWhitespace }
    guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return code
}
struct Browser {
    let identifier: String
    let path: String
    let dialogNames: [String]
}
let browsers = [
    Browser(identifier: "net.imput.helium", path: "/Applications/Helium.app", dialogNames: ["Helium"]),
    Browser(identifier: "com.google.Chrome", path: "/Applications/Google Chrome.app", dialogNames: ["Chrome", "Google Chrome"])
]
func supportedBrowser(_ app: NSRunningApplication?) -> Browser? {
    guard let app else { return nil }
    return browsers.first {
        app.bundleIdentifier == $0.identifier && app.bundleURL?.resolvingSymlinksInPath().path == $0.path
    }
}
func browserIdentifier(for header: String) -> String? {
    browsers.first { browser in
        browser.dialogNames.contains { name in
            header == "Enable Password AutoFill for “\(name)”" || header == "Enable Password AutoFill for \"\(name)\"" ||
                header == "Enable Password AutoFill for \(name)"
        }
    }?.identifier
}
struct Discovery {
    let browserID: String
    let code: String
    let window: AXUIElement
    func matches(_ other: Discovery) -> Bool {
        browserID == other.browserID && code == other.code && CFEqual(window, other.window)
    }
}
func discover(in apps: [NSRunningApplication], for browserID: String? = nil) -> Discovery? {
    guard AXIsProcessTrusted() else { return nil }
    var matches: [Discovery] = []
    for app in apps {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.75)
        for window in attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            where text(window, kAXTitleAttribute) == "Verification Code" {
            var codes = Set<String>()
            var matchedBrowsers = Set<String>()
            var visited = 0
            func read(_ node: AXUIElement, _ depth: Int) {
                guard depth < 16, visited < 300 else { return }
                visited += 1
                for key in [kAXValueAttribute, kAXTitleAttribute] {
                    let value = text(node, key)
                    if let identifier = browserIdentifier(for: value) { matchedBrowsers.insert(identifier) }
                    if let code = parseCode(value) { codes.insert(code) }
                }
                for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { read(child, depth + 1) }
            }
            read(window, 0)
            guard matchedBrowsers.count == 1, let matchedBrowser = matchedBrowsers.first,
                  browserID == nil || browserID == matchedBrowser else { continue }
            if codes.count == 1, let code = codes.first {
                matches.append(Discovery(browserID: matchedBrowser, code: code, window: window))
            }
        }
    }
    return matches.count == 1 ? matches[0] : nil
}

let extensionID = "pejdijmoenmkgeppbflobdenhhabjlaj"
func validPromptURL(_ value: String) -> Bool {
    guard let url = URLComponents(string: value) else { return false }
    return url.scheme == "chrome-extension" && url.host == extensionID &&
        url.user == nil && url.password == nil && url.port == nil &&
        url.percentEncodedPath == "/page_popup.html"
}
func validPrefix(_ values: [String], code: String, index: Int) -> Bool {
    let digits = code.map(String.init)
    guard values.count == 6, digits.count == 6, (0..<6).contains(index) else { return false }
    return values.indices.allSatisfy { $0 < index ? values[$0] == digits[$0] : values[$0].isEmpty }
}
struct Destination {
    let browserID: String
    let pid: pid_t
    let area: AXUIElement
    let fields: [AXUIElement]
    let values: [String]
    let index: Int
    func matches(_ other: Destination) -> Bool {
        browserID == other.browserID && pid == other.pid && CFEqual(area, other.area) && fields.count == other.fields.count &&
            zip(fields, other.fields).allSatisfy { CFEqual($0, $1) }
    }
}
func element(_ root: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = attribute(root, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}
func destination() -> Destination? {
    guard let app = NSWorkspace.shared.frontmostApplication,
          let browser = supportedBrowser(app),
          let focused = element(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
          text(focused, kAXRoleAttribute) == kAXTextFieldRole else { return nil }
    var pid: pid_t = 0
    guard AXUIElementGetPid(focused, &pid) == .success, pid == app.processIdentifier else { return nil }
    return checkedFields(start: focused, browser: browser, pid: pid, focused: focused)
}

// An unfocused candidate may only be used to request focus, never for typing.
func checkedFields(start: AXUIElement, browser: Browser, pid: pid_t,
                   focused: AXUIElement? = nil) -> Destination? {
    var ancestor: AXUIElement? = start
    for _ in 0..<24 {
        guard let node = ancestor else { return nil }
        let role = text(node, kAXRoleAttribute)
        if role == "AXWebArea" {
            let rawURL = attribute(node, kAXURLAttribute)
            let url = (rawURL as? URL)?.absoluteString ?? (rawURL as? String ?? "")
            guard validPromptURL(url), text(node, kAXTitleAttribute) == "iCloud Passwords" else { return nil }
            var fields: [AXUIElement] = []
            var visited = 0
            var complete = true
            func walk(_ child: AXUIElement, _ depth: Int) {
                guard depth < 20, visited < 256 else { complete = false; return }
                visited += 1
                let role = text(child, kAXRoleAttribute)
                if role == "AXWebArea" && !CFEqual(child, node) { complete = false; return }
                if role == kAXTextFieldRole { fields.append(child) }
                for item in attribute(child, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(item, depth + 1) }
            }
            walk(node, 0)
            guard complete, fields.count == 6 else { return nil }
            let values = fields.map { text($0, kAXValueAttribute) }
            let index: Int
            if let focused {
                guard let i = fields.firstIndex(where: { CFEqual($0, focused) }) else { return nil }
                index = i
            } else {
                guard let i = values.firstIndex(of: "") else { return nil }
                index = i
            }
            for (i, field) in fields.enumerated() {
                guard (attribute(field, kAXEnabledAttribute) as? Bool) == true else { return nil }
                let identifier = text(field, "AXDOMIdentifier")
                if !identifier.isEmpty && identifier != "PIN\(i)" { return nil }
            }
            return Destination(browserID: browser.identifier, pid: pid, area: node, fields: fields,
                               values: values, index: index)
        }
        ancestor = element(node, kAXParentAttribute)
    }
    return nil
}

func pairingCandidate(_ app: NSRunningApplication, _ browser: Browser) -> Destination? {
    let pid = app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.25)
    if let local = element(root, kAXFocusedUIElementAttribute),
       let candidate = checkedFields(start: local, browser: browser, pid: pid) {
        return candidate
    }
    // Toolbar popovers can be separate AXWindows even while Chrome reports
    // the underlying tab as its focused window. Inspect browser chrome only.
    var windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
    if let selected = element(root, kAXFocusedWindowAttribute),
       !windows.contains(where: { CFEqual($0, selected) }) { windows.insert(selected, at: 0) }
    var remaining = 0
    var results = [Destination]()
    func visit(_ node: AXUIElement, _ depth: Int) {
        guard remaining > 0, depth < 14 else { return }
        remaining -= 1
        let role = text(node, kAXRoleAttribute)
        if ["AXToolbar", "AXTabGroup", "AXMenuBar", "AXMenu"].contains(role) { return }
        if role == "AXWebArea" {
            if let candidate = checkedFields(start: node, browser: browser, pid: pid) {
                results.append(candidate)
            }
            return
        }
        for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            guard remaining > 0 else { break }
            visit(child, depth + 1)
        }
    }
    for window in windows.prefix(32) {
        // The extension popover is untitled, or named after the extension.
        let title = text(window, kAXTitleAttribute)
        guard title.isEmpty || title.contains("iCloud Passwords") else { continue }
        remaining = 180
        visit(window, 0)
    }
    return results.count == 1 ? results.first : nil
}

final class OverlayClickSurface: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class HUD: NSPanel {
    let label = NSTextField(labelWithString: "")
    let clickSurface = OverlayClickSurface()
    var onFill: (() -> Void)?
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 184, height: 32),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        contentView!.wantsLayer = true
        contentView!.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        contentView!.layer?.cornerRadius = 10
        contentView!.layer?.cornerCurve = .continuous
        contentView!.layer?.masksToBounds = true
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        becomesKeyOnlyIfNeeded = true
        let icon = NSImageView(frame: NSRect(x: 6, y: 4, width: 24, height: 24))
        if let resource = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            icon.image = NSImage(contentsOf: resource)
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        contentView!.addSubview(icon)
        label.frame = NSRect(x: 36, y: 8, width: 136, height: 16)
        label.autoresizingMask = [.width, .height]
        label.font = .systemFont(ofSize: 12)
        label.textColor = NSColor(white: 0.92, alpha: 1)
        label.alignment = .center
        label.maximumNumberOfLines = 1
        label.drawsBackground = false
        contentView!.addSubview(label)
        clickSurface.frame = contentView!.bounds
        clickSurface.autoresizingMask = [.width, .height]
        clickSurface.onClick = { [weak self] in self?.onFill?() }
        contentView!.addSubview(clickSurface)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    func position(below window: AXUIElement) -> Bool {
        guard let position = attribute(window, kAXPositionAttribute),
              let size = attribute(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID(),
              let primaryScreen = NSScreen.screens.first else { return false }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return false }
        let origin = NSPoint(x: point.x + (dimensions.width - frame.width) / 2,
                             y: primaryScreen.frame.maxY - point.y - dimensions.height - frame.height - 6)
        if frame.origin != origin { setFrameOrigin(origin) }
        return true
    }
    var messageUntil: TimeInterval = 0
    func message(_ value: String, duration: Double) {
        label.stringValue = value
        messageUntil = ProcessInfo.processInfo.systemUptime + duration
    }
    func show(below window: AXUIElement) {
        if ProcessInfo.processInfo.systemUptime >= messageUntil {
            label.stringValue = "Click or ⌘↩ to fill"
        }
        guard position(below: window) else { orderOut(nil); return }
        orderFrontRegardless()
    }

}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var settingsWindow: NSWindow?
    var accessibilityLabel: NSTextField?
    var settingsTimer: Timer?
    var trusted = false
    var enabled: Bool { !UserDefaults.standard.bool(forKey: "paused") }
    var hud: HUD?
    var helpers: [NSRunningApplication] = []
    var observers: [pid_t: AXObserver] = [:]
    var fallback = false
    var timer: Timer?
    var pending: Discovery?
    var handled: Discovery?
    var approveKey: EventHotKeyRef?
    var manualKey: EventHotKeyRef?
    var handler: EventHandlerRef?
    var busy = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let app = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            if id.id == 1 { app.approve() }
            if id.id == 3 { app.scan() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        _ = bind(3, UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey | cmdKey), &manualKey)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(settingsRequested),
            name: Notification.Name("local.zimeng.verification-code-shortcut.settings"), object: String(getuid()))
        connect()
        if !CommandLine.arguments.contains("--background") {
            showSettings()
            if !AXIsProcessTrusted() {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    @objc func wake(_ notification: Notification) { connect() }
    @objc func settingsRequested(_ notification: Notification) { showSettings() }
    @objc func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 212),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Chromakey Focus"
            window.isReleasedWhenClosed = false
            let toggle = NSButton(checkboxWithTitle: "Enabled", target: self, action: #selector(toggleEnabled))
            toggle.state = enabled ? .on : .off
            toggle.frame = NSRect(x: 20, y: 162, width: 260, height: 24)
            window.contentView?.addSubview(toggle)
            let label = NSTextField(labelWithString: "")
            label.frame = NSRect(x: 20, y: 130, width: 260, height: 20)
            label.font = .systemFont(ofSize: 13)
            window.contentView?.addSubview(label)
            accessibilityLabel = label
            let permissions = NSButton(title: "Accessibility Settings…", target: self, action: #selector(settings))
            permissions.bezelStyle = .rounded
            permissions.frame = NSRect(x: 16, y: 87, width: 268, height: 32)
            window.contentView?.addSubview(permissions)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            let release = NSTextField(labelWithString: "Version \(version) · Build \(build)")
            release.frame = NSRect(x: 20, y: 55, width: 260, height: 16)
            release.font = .systemFont(ofSize: 11)
            release.textColor = .secondaryLabelColor
            window.contentView?.addSubview(release)
            let copyright = NSTextField(labelWithString: "© \(Calendar.current.component(.year, from: Date())) Zimeng Xiong")
            copyright.frame = NSRect(x: 20, y: 15, width: 128, height: 16)
            copyright.font = .systemFont(ofSize: 10.5)
            copyright.textColor = .secondaryLabelColor
            window.contentView?.addSubview(copyright)
            let github = NSTextField(labelWithAttributedString: NSAttributedString(string: "GitHub", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .link: URL(string: "https://github.com/ZimengXiong/chromakey")!
            ]))
            github.frame = NSRect(x: 150, y: 15, width: 48, height: 16)
            github.isSelectable = true
            github.allowsEditingTextAttributes = true
            window.contentView?.addSubview(github)
            let quit = NSButton(title: "Quit", target: self, action: #selector(quit))
            quit.bezelStyle = .rounded
            quit.frame = NSRect(x: 210, y: 8, width: 74, height: 28)
            window.contentView?.addSubview(quit)
            window.center()
            settingsWindow = window
        }
        updateSettings()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if settingsTimer == nil {
            settingsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.settingsWindow?.isVisible == true { self.updateSettings() }
                else { self.settingsTimer?.invalidate(); self.settingsTimer = nil }
            }
        }
    }
    func updateSettings() {
        accessibilityLabel?.stringValue = AXIsProcessTrusted() ? "Accessibility: Allowed" : "Accessibility: Not allowed"
    }
    @objc func toggleEnabled(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state != .on, forKey: "paused")
        if !enabled { releaseBrowserRequests() }
        clear()
        handled = nil
        connect()
    }
    @objc func appChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.PasswordManagerBrowserExtensionHelper" else { return }
        connect()
    }
    func connect() {
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers.removeAll()
        helpers = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.apple.PasswordManagerBrowserExtensionHelper" && !$0.isTerminated
        }
        trusted = AXIsProcessTrusted()
        fallback = !trusted
        if !fallback {
            for app in helpers {
                var observer: AXObserver?
                let result = AXObserverCreate(app.processIdentifier, { _, element, _, context in
                    guard let context else { return }
                    let app = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
                    app.watch(element)
                    app.poll()
                }, &observer)
                guard result == .success, let observer else { fallback = true; continue }
                let root = AXUIElementCreateApplication(app.processIdentifier)
                let context = Unmanaged.passUnretained(self).toOpaque()
                var registered = false
                for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                             kAXMainWindowChangedNotification, kAXFocusedUIElementChangedNotification,
                             kAXCreatedNotification, kAXLayoutChangedNotification, kAXValueChangedNotification] {
                    if AXObserverAddNotification(observer, root, name as CFString, context) == .success {
                        registered = true
                    }
                }
                guard registered else { fallback = true; continue }
                observers[app.processIdentifier] = observer
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
        }
        poll()
    }
    func watch(_ window: AXUIElement) {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        guard let observer = observers[pid] else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXUIElementDestroyedNotification, kAXMovedNotification, kAXResizedNotification,
                     kAXLayoutChangedNotification, kAXValueChangedNotification, kAXCreatedNotification,
                     kAXElementBusyChangedNotification, kAXTitleChangedNotification] {
            AXObserverAddNotification(observer, window, name as CFString, context)
        }
        var visited = 0
        func subscribe(_ node: AXUIElement, _ depth: Int) {
            guard depth < 16, visited < 300 else { return }
            visited += 1
            for name in [kAXValueChangedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
                AXObserverAddNotification(observer, node, name as CFString, context)
            }
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { subscribe(child, depth + 1) }
        }
        subscribe(window, 0)
    }
    func updateTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self else { return }
            let live = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == "com.apple.PasswordManagerBrowserExtensionHelper" && !$0.isTerminated
            }
            if Set(live.map(\.processIdentifier)) != Set(self.helpers.map(\.processIdentifier)) ||
                AXIsProcessTrusted() != self.trusted || (self.fallback && AXIsProcessTrusted()) {
                self.connect()
            } else { self.poll() }
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func bind(_ id: UInt32, _ key: UInt32, _ modifiers: UInt32, _ ref: inout EventHotKeyRef?) -> Bool {
        RegisterEventHotKey(key, modifiers, EventHotKeyID(signature: 0x56435343, id: id),
                            GetApplicationEventTarget(), 0, &ref) == noErr
    }
    func clear() {
        pending = nil
        if let approveKey { UnregisterEventHotKey(approveKey) }; approveKey = nil
        hud?.orderOut(nil)
    }
    func poll() {
        autoreleasepool { refresh() }
    }
    // Chromium's ChromeBrowserApplication debounces AXEnhancedUserInterface
    // for two seconds. Repeatedly setting it can postpone activation forever.
    var requestedAX = [pid_t: NSRunningApplication]()
    func prepareBrowser(_ app: NSRunningApplication) {
        requestedAX = requestedAX.filter { !$0.value.isTerminated }
        let pid = app.processIdentifier
        guard requestedAX[pid] == nil else { return }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        _ = attribute(root, kAXRoleAttribute)
        if app.bundleIdentifier == "com.google.Chrome" {
            _ = AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            requestedAX[pid] = app
        } else {
            _ = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            requestedAX[pid] = app
        }
        _ = element(root, kAXFocusedUIElementAttribute)
    }
    func releaseBrowserRequests() {
        for (pid, app) in requestedAX where !app.isTerminated {
            let root = AXUIElementCreateApplication(pid)
            let key = app.bundleIdentifier == "com.google.Chrome" ? "AXEnhancedUserInterface" : "AXManualAccessibility"
            AXUIElementSetAttributeValue(root, key as CFString, kCFBooleanFalse)
        }
        requestedAX.removeAll()
    }
    func applicationWillTerminate(_ notification: Notification) { releaseBrowserRequests() }
    func refresh() {
        guard !busy else { return }
        defer { updateTimer() }
        guard enabled else { clear(); handled = nil; return }
        guard let found = discover(in: helpers, for: supportedBrowser(NSWorkspace.shared.frontmostApplication)?.identifier) else { clear(); handled = nil; return }
        if handled?.matches(found) == true { return }
        if pending?.matches(found) == true {
            hud?.show(below: found.window)
            return
        }
        clear()
        pending = found
        // Ask Chromium for its accessibility tree before the user's click.
        // Do not activate a window or touch a field until approval.
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: found.browserID)
            .first(where: { supportedBrowser($0)?.identifier == found.browserID }) {
            prepareBrowser(app)
        }
        _ = bind(1, UInt32(kVK_Return), UInt32(cmdKey), &approveKey)
        watch(found.window)
        if hud == nil {
            hud = HUD()
            hud?.onFill = { [weak self] in self?.approve(click: true) }
        }
        hud?.show(below: found.window)
    }
    @objc func scan() { handled = nil; clear(); connect() }
    func focusPopup(_ target: Destination) {
        let field = target.fields[target.index]
        if let win = element(field, kAXWindowAttribute) ?? element(target.area, kAXWindowAttribute) {
            AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(field, kAXPressAction as CFString)
    }
    func approve(click: Bool = false) {
        guard enabled, !busy, let found = pending,
              let current = discover(in: helpers, for: found.browserID), current.matches(found) else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: found.browserID)
            .filter { !$0.isTerminated && supportedBrowser($0)?.identifier == found.browserID }
        guard apps.count == 1, let app = apps.first, let browser = supportedBrowser(app) else {
            hud?.message("Check browser", duration: 2)
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard click || front?.processIdentifier == app.processIdentifier ||
              helpers.contains(where: { $0.processIdentifier == front?.processIdentifier }) else { return }
        busy = true
        prepareBrowser(app)
        if let target = destination(), target.pid == app.processIdentifier,
           target.browserID == found.browserID,
           validPrefix(target.values, code: found.code, index: target.index) {
            clear()
            waitForRelease(found, target, 0)
            return
        }
        hud?.message("Focusing…", duration: 5)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let candidate = pairingCandidate(app, browser)
        if let candidate, validPrefix(candidate.values, code: found.code, index: candidate.index) {
            focusPopup(candidate)
        }
        if !app.isActive {
            _ = app.activate(options: [])
            if !app.isActive {
                AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
        }
        acquire(found, app, browser, candidate, ProcessInfo.processInfo.systemUptime + 5, 0)
    }
    func acquire(_ found: Discovery, _ app: NSRunningApplication, _ browser: Browser,
                 _ pinned: Destination?, _ deadline: TimeInterval, _ attempt: Int) {
        guard enabled, !app.isTerminated, let current = discover(in: helpers, for: found.browserID),
              current.matches(found) else { finish(); return }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            hud?.message(!app.isActive ? "Chrome inactive" : (pinned == nil ? "No PIN window" : "PIN focus failed"), duration: 4)
            finish()
            return
        }
        var candidate = pinned
        if !app.isActive && attempt > 3, let front = NSWorkspace.shared.frontmostApplication,
           !helpers.contains(where: { $0.processIdentifier == front.processIdentifier }),
           front.processIdentifier != app.processIdentifier { finish(); return }
        if !app.isActive && attempt % 8 == 4 {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        // Chrome may replace the AX tree on activation. Re-discover the
        // destination from the system focus, and pin it only once typing begins.
        if app.isActive {
            if let target = destination(), target.pid == app.processIdentifier,
               target.browserID == found.browserID,
               validPrefix(target.values, code: found.code, index: target.index) {
                clear()
                waitForRelease(found, target, 0)
                return
            }
            if attempt % 8 == 5 {
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.25)
                _ = attribute(root, kAXRoleAttribute)
                _ = attribute(root, kAXWindowsAttribute)
            }
            if attempt % 4 == 0, let next = pairingCandidate(app, browser),
               validPrefix(next.values, code: found.code, index: next.index) {
                candidate = next
                focusPopup(next)
            }
        }
        let nextCandidate = candidate
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.acquire(found, app, browser, nextCandidate, deadline, attempt + 1)
        }
    }
    func waitForRelease(_ found: Discovery, _ target: Destination, _ attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if !flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty {
                if attempts < 40 { self.waitForRelease(found, target, attempts + 1) }
                else { self.finish() }
                return
            }
            self.type(found, target: target, index: target.index)
        }
    }
    func finish() { busy = false; poll() }
    func type(_ found: Discovery, target: Destination, index: Int, retry: Int = 0) {
        guard enabled, let current = discover(in: helpers, for: found.browserID), current.matches(found)
            else { finish(); return }
        guard let focused = destination(), focused.matches(target) else {
            // A field can disappear briefly between key events. Do not send
            // a digit unless the exact original elements have returned.
            if retry < 8, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
                    self?.type(found, target: target, index: index, retry: retry + 1)
                }
            } else { finish() }
            return
        }
        if focused.index != index || !validPrefix(focused.values, code: found.code, index: index) {
            let waiting = index > 0 && (focused.index == index - 1 || focused.index == index) &&
                (validPrefix(focused.values, code: found.code, index: index - 1) ||
                 validPrefix(focused.values, code: found.code, index: index))
            if waiting && retry < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
                    self?.type(found, target: target, index: index, retry: retry + 1)
                }
            } else { finish() }
            return
        }
        var digit = Array(found.code.utf16)[index]
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { finish(); return }
        for event in [down, up] {
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &digit)
            event.postToPid(target.pid)
        }
        if index < 5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.type(found, target: target, index: index + 1)
            }
        } else {
            handled = found
            finish()
        }
    }
    @objc func settings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Verification Code Shortcut")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    guard lockInstance(at: directory.appendingPathComponent("instance.lock").path) >= 0 else {
        if !CommandLine.arguments.contains("--background") {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("local.zimeng.verification-code-shortcut.settings"),
                object: String(getuid()), userInfo: nil, deliverImmediately: true)
        }
        exit(0)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
