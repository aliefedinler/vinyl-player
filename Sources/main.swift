// Vinyl: a pixel-art turntable that shows what the Spotify desktop app is playing.
// A borderless floating window hosts web/index.html; this file talks to Spotify
// over AppleScript and passes state into the page.

import Cocoa
import WebKit
import ImageIO
import ServiceManagement

let spotifyBundleID = "com.spotify.client"
let artWidth = 150   // canvas size in art pixels, incl. the 2px drop shadow (see index.html)
let artHeight = 80
let miniArtWidth = 82   // mini mode shows only the turntable: its 80 columns plus the shadow
let turntableStyles = ["album", "wood", "chrome", "black"]

// MARK: - Spotify over AppleScript

struct Track: Codable, Equatable {
    var id: String
    var name: String
    var artist: String
    var album: String
    var artUrl: String
    var duration: Double   // milliseconds

    var json: [String: Any] {
        ["id": id, "name": name, "artist": artist, "album": album, "artUrl": artUrl, "duration": duration]
    }
}

struct Snapshot {
    var running = false
    var authorized = true
    var state = "stopped"
    var track: Track?
    var position: Double = 0
    var volume: Int?        // 0...100
    var shuffling: Bool?
    var repeating: Bool?
}

/// Every Apple event to Spotify takes 30 to 200 ms, so this class is used only from
/// AppDelegate.spotifyQueue, never from the main thread: the window keeps animating while it waits.
final class Spotify {
    private var stateScript: NSAppleScript?
    private var commandScripts: [String: NSAppleScript] = [:]

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: spotifyBundleID).isEmpty
    }

    /// Reads the player. Never launches Spotify: the caller checks `isRunning` on the main thread first.
    func snapshot(running: Bool) -> Snapshot {
        var snap = Snapshot()
        guard running else { return snap }
        snap.running = true
        if stateScript == nil {
            stateScript = NSAppleScript(source: """
            with timeout of 3 seconds
              tell application id "com.spotify.client"
                set ps to player state as string
                if ps is "stopped" then return {ps}
                set t to current track
                set tid to ""
                set tname to ""
                set tartist to ""
                set talbum to ""
                set tart to ""
                set tdur to 0
                try
                  set tid to id of t
                end try
                try
                  set tname to name of t
                end try
                try
                  set tartist to artist of t
                end try
                try
                  set talbum to album of t
                end try
                try
                  set tart to artwork url of t
                end try
                try
                  set tdur to duration of t
                end try
                set vol to -1
                set shuf to false
                set rep to false
                try
                  set vol to sound volume
                end try
                try
                  set shuf to shuffling
                end try
                try
                  set rep to repeating
                end try
                return {ps, tid, tname, tartist, talbum, tart, tdur, player position, vol, shuf, rep}
              end tell
            end timeout
            """)
        }
        var error: NSDictionary?
        let result = stateScript?.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 || code == -1744 { snap.authorized = false }   // user said no to Automation
            if code == -600 { snap.running = false }                       // quit between checks
            return snap
        }
        guard let d = result, d.numberOfItems >= 1 else { return snap }
        snap.state = d.atIndex(1)?.stringValue ?? "stopped"
        guard d.numberOfItems >= 8, let id = d.atIndex(2)?.stringValue, !id.isEmpty else {
            snap.state = "stopped"
            return snap
        }
        snap.track = Track(
            id: id,
            name: d.atIndex(3)?.stringValue ?? "",
            artist: d.atIndex(4)?.stringValue ?? "",
            album: d.atIndex(5)?.stringValue ?? "",
            artUrl: d.atIndex(6)?.stringValue ?? "",
            duration: d.atIndex(7)?.doubleValue ?? 0
        )
        snap.position = d.atIndex(8)?.doubleValue ?? 0
        if d.numberOfItems >= 11 {
            let vol = Int(d.atIndex(9)?.int32Value ?? -1)
            snap.volume = (0...100).contains(vol) ? vol : nil
            snap.shuffling = d.atIndex(10)?.booleanValue
            snap.repeating = d.atIndex(11)?.booleanValue
        }
        return snap
    }

    /// Runs one Spotify command, e.g. "playpause" or "next track".
    func run(_ command: String) {
        let source = "with timeout of 3 seconds\ntell application id \"com.spotify.client\" to \(command)\nend timeout"
        let script = commandScripts[source] ?? NSAppleScript(source: source)
        if command.hasPrefix("playpause") || command.hasSuffix(" track") { commandScripts[source] = script }
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error { NSLog("Vinyl: Spotify command failed: \(command) \(error)") }
    }
}

// MARK: - Window and web view

final class PlayerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class PlayerWebView: WKWebView {
    /// Rects (in art pixels) that are controls; a mouse-down anywhere else drags the window.
    var controlRegions: [NSRect] = []
    var pixelScale: CGFloat = 2
    var contextMenu: (() -> NSMenu)?
    var onResizeDrag: ((NSEvent) -> Void)?
    var onMagnify: ((NSEvent) -> Void)?
    var gripMinX: CGFloat = 138   // the resize grip's left edge, in art pixels

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let y = isFlipped ? p.y : bounds.height - p.y
        let art = NSPoint(x: p.x / pixelScale, y: y / pixelScale)
        if art.x >= gripMinX, art.y >= 72, let onResizeDrag {   // resize grip, bottom-right corner
            onResizeDrag(event)
        } else if controlRegions.contains(where: { $0.contains(art) }) {
            super.mouseDown(with: event)
        } else {
            window?.performDrag(with: event)
        }
    }

    override func magnify(with event: NSEvent) { onMagnify?(event) }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = contextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

final class MenuAction: NSMenuItem {
    private var handler: (() -> Void)?
    convenience init(_ title: String, key: String = "", checked: Bool = false, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: key)
        self.handler = handler
        self.target = self
        self.state = checked ? .on : .off
    }
    @objc private func fire() { handler?() }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: PlayerWindow!
    private var web: PlayerWebView!
    private let spotify = Spotify()
    private let spotifyQueue = DispatchQueue(label: "local.vinyl.spotify", qos: .userInitiated)
    private var polling = false, pollAgain = false
    private var commandGen = 0   // bumps on each command; a read that began before it is out of date
    private var timer: Timer?
    private var pageReady = false
    private var lastTrack: Track?
    private var recents: [Track] = []
    private var artSent = Set<String>()
    private var artLoading = Set<String>()
    private var artFailed = Set<String>()
    private let defaults = UserDefaults.standard

    private var scale = 2                       // points per art pixel, right now
    private var lastScreenID: CGDirectDisplayID?
    private var screenCheck: DispatchWorkItem?
    private var pinch: CGFloat = 0
    private var lastReopen = Date.distantPast

    /// Each screen keeps its own size: big on a large monitor, small on the laptop.
    private var scaleByScreen: [String: Int] {
        get { defaults.dictionary(forKey: "scaleByScreen") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "scaleByScreen") }
    }
    private var crackle: String {
        get { defaults.string(forKey: "crackle") ?? "soft" }
        set { defaults.set(newValue, forKey: "crackle") }
    }
    private var keepOnTop: Bool {
        get { defaults.object(forKey: "keepOnTop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "keepOnTop") }
    }
    private var mini: Bool {
        get { defaults.bool(forKey: "mini") }
        set { defaults.set(newValue, forKey: "mini") }
    }
    private var style: String {
        get { turntableStyles.contains(defaults.string(forKey: "style") ?? "") ? defaults.string(forKey: "style")! : "album" }
        set { defaults.set(newValue, forKey: "style") }
    }
    private var menuBar: Bool {
        get { defaults.bool(forKey: "menuBar") }
        set { defaults.set(newValue, forKey: "menuBar") }
    }
    /// Window width in art pixels: the whole player, or only the turntable in mini mode.
    private var artW: Int { mini ? miniArtWidth : artWidth }

    private var lastSnap = Snapshot()
    private var lastSnapAt = Date()
    private let spotifyWeb = SpotifyWeb()
    private var likedCache: [String: Bool] = [:]
    private var likeCheckedAt: [String: Date] = [:]
    private var likeChecking = Set<String>()
    private var statusItem: NSStatusItem?
    private var statusFrames: [NSImage] = []
    private var statusStep = 0
    private var statusTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        loadRecents()

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "vinyl")
        config.mediaTypesRequiringUserActionForPlayback = []

        if let start = savedScreen() ?? screenUnderMouse() ?? NSScreen.main { scale = scaleFor(start) }
        let size = NSSize(width: artW * scale, height: artHeight * scale)
        window = PlayerWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false   // the page draws its own hard pixel shadow
        window.level = keepOnTop ? .floating : .normal
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.title = "Vinyl"

        web = PlayerWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.pixelScale = CGFloat(scale)
        web.contextMenu = { [unowned self] in self.makeMenu() }
        web.onResizeDrag = { [unowned self] event in self.resizeDrag(event) }
        web.onMagnify = { [unowned self] event in self.pinchResize(event) }
        web.gripMinX = CGFloat(artW - 12)
        window.contentView = web

        placeWindow()
        lastScreenID = window.screen.flatMap(displayID)
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.defaults.set(NSStringFromPoint(self.window.frame.origin), forKey: "origin")
            self.scheduleScreenCheck()
        }
        nc.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { [weak self] _ in
            self?.scheduleScreenCheck()
        }
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.ensureOnScreen()
        }

        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "web") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        spotifyWeb.onChange = { [weak self] in
            guard let self else { return }
            self.likedCache.removeAll(); self.likeCheckedAt.removeAll()
            if let id = self.lastSnap.track?.id { self.refreshLiked(id, force: true) }
            self.pushState()
        }
        spotifyWeb.onError = { [weak self] text in self?.showProblem("Likes", text) }
        if menuBar { setMenuBar(true) }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.poll() }
        if let path = ProcessInfo.processInfo.environment["VINYL_SNAPSHOT"] { scheduleSnapshot(to: path) }
        // Spotify announces track and play/pause changes; react at once instead of waiting for the timer.
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] _ in self?.pollSoon() }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.pollSoon() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Dock click or opening the app again: blink where it is. Do it again within 4 seconds,
    /// or when the window is off every screen, and it comes to the screen under the pointer.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let again = Date().timeIntervalSince(lastReopen) < 4
        lastReopen = Date()
        summon(move: again || !isOnAnyScreen())
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(MenuAction("Bring Window Here") { [unowned self] in self.summon(move: true) })
        menu.addItem(MenuAction("Bigger") { [unowned self] in self.setScale(self.scale + 1) })
        menu.addItem(MenuAction("Smaller") { [unowned self] in self.setScale(self.scale - 1) })
        return menu
    }

    // MARK: Size and screens

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private func screenKey(_ screen: NSScreen) -> String { screen.localizedName }

    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    private func savedScreen() -> NSScreen? {
        guard let saved = defaults.string(forKey: "origin") else { return nil }
        let origin = NSPointFromString(saved)
        return NSScreen.screens.first { $0.frame.contains(origin) }
    }

    private func isOnAnyScreen() -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersection(window.frame).width > 40 }
    }

    private func maxScale(on screen: NSScreen?) -> Int {
        guard let vf = (screen ?? NSScreen.main)?.visibleFrame else { return 4 }
        return max(2, min(16, Int(vf.width / CGFloat(artW)), Int(vf.height / CGFloat(artHeight))))
    }

    /// The size saved for a screen, or about a fifth of its width the first time.
    private func scaleFor(_ screen: NSScreen) -> Int {
        let fallback = Int((screen.visibleFrame.width * 0.18 / CGFloat(artWidth)).rounded())
        return min(max(2, scaleByScreen[screenKey(screen)] ?? fallback), maxScale(on: screen))
    }

    private func constrain(_ frame: NSRect, to vf: NSRect) -> NSRect {
        var r = frame
        r.origin.x = min(max(r.minX, vf.minX), vf.maxX - r.width)
        r.origin.y = min(max(r.minY, vf.minY), vf.maxY - r.height)
        return r
    }

    /// Resizes around the top-left corner and keeps the window on its screen.
    private func setScale(_ requested: Int, remember: Bool = true) {
        let screen = window.screen ?? NSScreen.main
        let s = min(max(2, requested), maxScale(on: screen))
        if remember, let screen {
            var all = scaleByScreen
            all[screenKey(screen)] = s
            scaleByScreen = all
        }
        scale = s
        let old = window.frame
        let size = NSSize(width: CGFloat(artW * s), height: CGFloat(artHeight * s))
        var frame = NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height)
        if let vf = screen?.visibleFrame { frame = constrain(frame, to: vf) }
        window.setFrame(frame, display: true)
        web.pixelScale = CGFloat(s)
        lastScreenID = window.screen.flatMap(displayID)
        sendSettings()
    }

    /// Dragging the bottom-right grip snaps to whole-pixel sizes so the art stays crisp.
    private func resizeDrag(_ down: NSEvent) {
        // Positions come from the events themselves (in screen points), not the cursor, so the
        // math also holds for events that do not move the pointer, such as accessibility tools.
        let start = window.convertPoint(toScreen: down.locationInWindow), startFrame = window.frame
        let grabX = startFrame.maxX - start.x, grabY = start.y - startFrame.minY
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = window.convertPoint(toScreen: event.locationInWindow)
            let width = p.x + grabX - window.frame.minX
            let height = window.frame.maxY - (p.y - grabY)
            let target = Int(((width / CGFloat(artW) + height / CGFloat(artHeight)) / 2).rounded())
            if target != scale { setScale(target) }
            if event.type == .leftMouseUp { break }
        }
    }

    private func pinchResize(_ event: NSEvent) {
        if event.phase == .began { pinch = 0 }
        pinch += event.magnification
        if pinch > 0.12 { pinch = 0; setScale(scale + 1) }
        else if pinch < -0.12 { pinch = 0; setScale(scale - 1) }
    }

    private func scheduleScreenCheck() {
        screenCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.screenChanged() }
        screenCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Once the window has been dragged onto another screen, switch to that screen's size.
    private func screenChanged() {
        guard let screen = window.screen else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 { scheduleScreenCheck(); return }   // still dragging
        let id = displayID(screen)
        guard id != lastScreenID else { return }
        lastScreenID = id
        let s = scaleFor(screen)
        if s != scale { setScale(s, remember: false) }
    }

    private func ensureOnScreen() {
        if isOnAnyScreen() { scheduleScreenCheck() } else { summon(move: true) }
    }

    /// Brings the window forward and blinks its frame; with move, puts it under the pointer first.
    private func summon(move: Bool) {
        if move, let target = screenUnderMouse() ?? NSScreen.main {
            let s = scaleFor(target)
            let mouse = NSEvent.mouseLocation
            let size = NSSize(width: CGFloat(artW * s), height: CGFloat(artHeight * s))
            let frame = NSRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
            scale = s
            window.setFrame(constrain(frame, to: target.visibleFrame), display: true)
            web.pixelScale = CGFloat(s)
            lastScreenID = displayID(target)
            sendSettings()
        }
        window.orderFrontRegardless()
        window.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        sendToPage(["type": "ping"])
    }

    /// Debug aid: VINYL_SNAPSHOT=/path/shot.png saves the player as an image 6 seconds after launch.
    private func scheduleSnapshot(to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in   // start-up done: measure from here
            self?.web.evaluateJavaScript("window.VinylDebug && VinylDebug.resetGap()", completionHandler: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            // The last read, not a fresh one: reading Spotify here would stall the frames being measured.
            let snap = self.lastSnap
            FileHandle.standardError.write("Vinyl state: running=\(snap.running) authorized=\(snap.authorized) state=\(snap.state) track=\(snap.track?.name ?? "-") pos=\(snap.position) volume=\(snap.volume.map(String.init) ?? "-") shuffle=\(snap.shuffling.map(String.init) ?? "-") repeat=\(snap.repeating.map(String.init) ?? "-")\n".data(using: .utf8)!)
            FileHandle.standardError.write("Vinyl window: occlusion visible=\(self.window.occlusionState.contains(.visible)) frame=\(self.window.frame)\n".data(using: .utf8)!)
            self.web.evaluateJavaScript("VinylDebug.info()") { info, _ in
                FileHandle.standardError.write("Vinyl page: \(info ?? "-")\n".data(using: .utf8)!)
            }
            self.web.evaluateJavaScript("window.VinylDebug && VinylDebug.advance(4)") { _, _ in
            self.web.takeSnapshot(with: nil) { image, error in
                guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    FileHandle.standardError.write("Vinyl snapshot failed: \(String(describing: error))\n".data(using: .utf8)!)
                    return
                }
                try? png.write(to: URL(fileURLWithPath: path))
            }
            }
        }
    }

    private func placeWindow() {
        if let saved = defaults.string(forKey: "origin") {
            let origin = NSPointFromString(saved)
            let frame = NSRect(origin: origin, size: window.frame.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
                window.setFrameOrigin(origin)
                return
            }
        }
        if let screen = (screenUnderMouse() ?? NSScreen.main)?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: screen.maxX - window.frame.width - 24, y: screen.maxY - window.frame.height - 24))
        }
    }

    // MARK: Polling

    /// Reads now, and again shortly after, once Spotify has settled (artwork, position).
    private func pollSoon() {
        poll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.poll() }
    }

    /// Reads Spotify on the background queue. One read at a time; requests that arrive meanwhile
    /// fold into a single follow-up read. A read that started before a command is thrown away.
    private func poll() {
        guard pageReady else { return }
        if polling { pollAgain = true; return }
        let running = spotify.isRunning
        guard running else { apply(Snapshot()); return }
        polling = true
        let gen = commandGen
        spotifyQueue.async { [spotify] in
            let snap = spotify.snapshot(running: true)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.polling = false
                let stale = gen != self.commandGen
                if !stale { self.apply(snap) }
                if stale || self.pollAgain { self.pollAgain = false; self.poll() }
            }
        }
    }

    /// Sends a command to Spotify on the background queue, then reads the result.
    private func command(_ text: String) {
        commandGen += 1
        spotifyQueue.async { [spotify] in spotify.run(text) }
        pollSoon()
    }

    private func apply(_ snap: Snapshot) {
        if let track = snap.track, track.id != lastTrack?.id {
            if let previous = lastTrack, !previous.id.hasPrefix("spotify:ad:") {
                recents.removeAll { $0.id == previous.id || $0.id == track.id }
                recents.insert(previous, at: 0)
                recents = Array(recents.prefix(5))
            } else {
                recents.removeAll { $0.id == track.id }
            }
            lastTrack = track
            saveRecents()
        }
        ensureArt(snap.track?.artUrl)
        recents.forEach { ensureArt($0.artUrl) }
        if let id = snap.track?.id { refreshLiked(id) }
        lastSnap = snap
        lastSnapAt = Date()
        pushState()
        updateStatusItem()
    }

    /// Sends the latest Spotify state to the page, with the position moved on to now.
    private func pushState() {
        let snap = lastSnap
        let elapsed = snap.state == "playing" ? Date().timeIntervalSince(lastSnapAt) : 0
        var message: [String: Any] = [
            "type": "state", "running": snap.running, "authorized": snap.authorized,
            "state": snap.state, "position": snap.position + elapsed,
            "recents": recents.map(\.json), "likeConnected": spotifyWeb.isConnected,
        ]
        message["track"] = snap.track?.json ?? NSNull()
        message["volume"] = snap.volume ?? NSNull()
        message["shuffle"] = snap.shuffling ?? NSNull()
        message["repeat"] = snap.repeating ?? NSNull()
        message["liked"] = snap.track.flatMap { likedCache[$0.id] } ?? NSNull()
        sendToPage(message)
    }

    // MARK: Likes

    /// Asks Spotify whether a song is liked: when it first plays, then at most every 15 seconds,
    /// so a like made in Spotify itself shows up here too.
    private func refreshLiked(_ id: String, force: Bool = false) {
        guard spotifyWeb.isConnected, id.hasPrefix("spotify:track:"), !likeChecking.contains(id) else { return }
        if !force, let at = likeCheckedAt[id], Date().timeIntervalSince(at) < 15 { return }
        likeCheckedAt[id] = Date()
        likeChecking.insert(id)
        spotifyWeb.isSaved(id) { [weak self] saved in
            guard let self else { return }
            self.likeChecking.remove(id)
            if let saved, self.likedCache[id] != saved { self.likedCache[id] = saved; self.pushState() }
        }
    }

    private func setLiked(_ id: String, _ on: Bool) {
        guard spotifyWeb.isConnected, id.hasPrefix("spotify:track:") else { return }
        likedCache[id] = on
        likeCheckedAt[id] = Date()
        pushState()
        spotifyWeb.setSaved(id, on) { [weak self] ok in
            guard let self, !ok else { return }
            self.likedCache[id] = !on
            self.pushState()
            self.showProblem("Likes", "Spotify did not save that change. If this keeps happening, your Spotify developer app may need you added under User Management, and Spotify requires its owner to have Premium.")
        }
    }

    /// Asks for the Client ID of the user's own Spotify developer app, then starts the sign-in.
    private func showLikeSetup() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Connect Spotify for likes"
        alert.informativeText = """
        Liking a song needs the Spotify Web API, and that needs a developer app of your own. It is free, but Spotify requires its owner to have Premium.

        1. Click Open Dashboard, sign in and create an app. Tick Web API.
        2. Add the redirect URI below to the app.
        3. Copy the app's Client ID, paste it here and click Connect. Your browser opens so you can approve.
        """
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
        let uriLabel = NSTextField(labelWithString: "Redirect URI")
        uriLabel.frame = NSRect(x: 0, y: 78, width: 320, height: 18)
        let uriField = NSTextField(string: SpotifyWeb.redirectURI)
        uriField.isEditable = false
        uriField.isSelectable = true
        uriField.frame = NSRect(x: 0, y: 54, width: 320, height: 22)
        let idLabel = NSTextField(labelWithString: "Client ID")
        idLabel.frame = NSRect(x: 0, y: 28, width: 320, height: 18)
        let idField = NSTextField(string: spotifyWeb.clientID ?? "")
        idField.placeholderString = "Paste the Client ID"
        idField.frame = NSRect(x: 0, y: 4, width: 320, height: 22)
        [uriLabel, uriField, idLabel, idField].forEach(box.addSubview)
        alert.accessoryView = box
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Open Dashboard")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = idField
        let answer = alert.runModal()
        if answer == .alertSecondButtonReturn {
            if let url = URL(string: "https://developer.spotify.com/dashboard") { NSWorkspace.shared.open(url) }
            DispatchQueue.main.async { [weak self] in self?.showLikeSetup() }
            return
        }
        guard answer == .alertFirstButtonReturn else { return }
        let id = idField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.range(of: "^[A-Za-z0-9]{16,64}$", options: .regularExpression) != nil else {
            showProblem("Likes", "That does not look like a Client ID. It is a string of letters and digits on your Spotify app's page.")
            return
        }
        spotifyWeb.connect(clientID: id)
    }

    private func showProblem(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private func sendToPage(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.Vinyl && window.Vinyl.receive(\(json))", completionHandler: nil)
    }

    private func sendSettings() {
        sendToPage(["type": "settings", "scale": scale, "crackle": crackle, "mini": mini, "style": style, "menuBar": menuBar])
    }

    // MARK: Album art (downloaded here, shrunk to 64x64, handed to the page as a data URL)

    private func ensureArt(_ url: String?) {
        guard let url, !url.isEmpty, !artSent.contains(url), !artLoading.contains(url), !artFailed.contains(url),
              let remote = URL(string: url), remote.scheme == "https" else { return }
        artLoading.insert(url)
        URLSession.shared.dataTask(with: remote) { [weak self] data, _, _ in
            let dataURL = data.flatMap { Self.thumbnail($0, size: 64) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.artLoading.remove(url)
                guard let dataURL else { self.artFailed.insert(url); return }
                self.artSent.insert(url)
                self.sendToPage(["type": "art", "url": url, "data": dataURL])
            }
        }.resume()
    }

    private static func thumbnail(_ data: Data, size: Int) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let out = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return nil }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    // MARK: Recents

    private func loadRecents() {
        if let data = defaults.data(forKey: "recents"), let list = try? JSONDecoder().decode([Track].self, from: data) {
            recents = list
        }
    }

    private func saveRecents() {
        if let data = try? JSONEncoder().encode(recents) { defaults.set(data, forKey: "recents") }
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "ready":
            pageReady = true
            artSent.removeAll()
            sendSettings()
            poll()
            sendToPage(["type": "ping"])   // blink once on launch so the window is easy to spot
        case "regions":
            if let rects = body["rects"] as? [[Double]] {
                web.controlRegions = rects.compactMap { $0.count == 4 ? NSRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
            }
        case "playpause":
            command("playpause")
        case "next":
            command("next track")
        case "prev":
            command("previous track")
        case "seek":
            if let pos = body["pos"] as? Double, pos.isFinite, pos >= 0 {
                command(String(format: "set player position to %.2f", pos))
            }
        case "play":
            if let id = body["id"] as? String,
               id.range(of: "^spotify:[A-Za-z0-9:._-]+$", options: .regularExpression) != nil {
                command("play track \"\(id)\"")
            }
        case "openSpotify":
            openSpotify()
        case "openSettings":
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        case "cycleCrackle":
            let levels = ["off", "soft", "loud"]
            crackle = levels[((levels.firstIndex(of: crackle) ?? 1) + 1) % levels.count]
            sendSettings()
        case "volume":
            if let v = body["value"] as? Double, v.isFinite { command("set sound volume to \(Int(min(100, max(0, v.rounded()))))") }
        case "shuffle":
            if let on = body["on"] as? Bool { command("set shuffling to \(on)") }
        case "repeat":
            if let on = body["on"] as? Bool { command("set repeating to \(on)") }
        case "like":
            if let id = body["id"] as? String, let on = body["on"] as? Bool,
               id.range(of: "^spotify:track:[A-Za-z0-9]+$", options: .regularExpression) != nil { setLiked(id, on) }
        case "likeSetup":
            DispatchQueue.main.async { [weak self] in self?.showLikeSetup() }
        case "toggleMini":
            setMini(!mini)
        case "cycleStyle":
            setStyle(turntableStyles[((turntableStyles.firstIndex(of: style) ?? 0) + 1) % turntableStyles.count])
        case "close":
            if menuBar { window.orderOut(nil) } else { NSApp.terminate(nil) }
        case "bigger":
            setScale(scale + 1)
        case "smaller":
            setScale(scale - 1)
        case "log":
            if let text = body["text"] as? String { NSLog("Vinyl page: %@", String(text.prefix(500))) }
        case "quit":
            NSApp.terminate(nil)
        default:
            break
        }
    }

    private func openSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: spotifyBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, _ in
            DispatchQueue.main.async { self?.pollSoon() }
        }
    }

    // MARK: Settings

    private func setCrackle(_ level: String) {
        crackle = level
        sendSettings()
    }

    private func setKeepOnTop(_ on: Bool) {
        keepOnTop = on
        window.level = on ? .floating : .normal
    }

    /// Mini mode hides the info panel; the window keeps its top-left corner and size step.
    private func setMini(_ on: Bool) {
        mini = on
        web.gripMinX = CGFloat(artW - 12)
        setScale(scale, remember: false)
    }

    private func setStyle(_ name: String) {
        style = name
        sendSettings()
    }

    // MARK: Open at login

    private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            showProblem("Open at login", "macOS did not accept the change: \(error.localizedDescription)")
        }
    }

    // MARK: Menu bar mode

    /// In menu bar mode Vinyl lives in the menu bar instead of the Dock: a small record there
    /// spins while music plays; click it to show or hide the player, right-click for the menu.
    private func setMenuBar(_ on: Bool) {
        menuBar = on
        if on {
            if statusItem == nil {
                if statusFrames.isEmpty { statusFrames = (0..<8).map(Self.recordIcon) }
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.button?.image = statusFrames[0]
                item.button?.target = self
                item.button?.action = #selector(statusItemClicked(_:))
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                statusItem = item
            }
            NSApp.setActivationPolicy(.accessory)
        } else {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
            statusItem = nil
            NSApp.setActivationPolicy(.regular)
            if !window.isVisible { summon(move: false) }
        }
        updateStatusItem()
        sendSettings()
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem?.menu = makeMenu()
            statusItem?.button?.performClick(nil)   // shows the menu
            statusItem?.menu = nil                  // so the next left click toggles again
            return
        }
        if window.isVisible { window.orderOut(nil) } else { summon(move: !isOnAnyScreen()) }
    }

    /// Spins the menu bar record while Spotify plays (8 frames a second), still otherwise.
    private func updateStatusItem() {
        guard let item = statusItem else { statusTimer?.invalidate(); statusTimer = nil; return }
        let t = lastSnap.track
        item.button?.toolTip = t.map { "\($0.name) - \($0.artist)" } ?? "Vinyl"
        let spinning = lastSnap.running && lastSnap.state == "playing"
        if spinning, statusTimer == nil {
            statusTimer = Timer.scheduledTimer(withTimeInterval: 0.125, repeats: true) { [weak self] _ in
                guard let self, let item = self.statusItem else { return }
                self.statusStep = (self.statusStep + 1) % self.statusFrames.count
                item.button?.image = self.statusFrames[self.statusStep]
            }
        } else if !spinning {
            statusTimer?.invalidate()
            statusTimer = nil
        }
    }

    /// A 16-point pixel record for the menu bar; `step` turns the glint on its rim by 1/8 turn.
    private static func recordIcon(_ step: Int) -> NSImage {
        let n = 16, k = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n * k, pixelsHigh: n * k, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: n, height: n)
        let glint = Double(step) / 8 * 2 * .pi
        for y in 0..<n {
            for x in 0..<n {
                let dx = Double(x) + 0.5 - 8, dy = Double(y) + 0.5 - 8, d = hypot(dx, dy)
                var on = d <= 7.4
                if d > 4.5 && d < 5.4 { on = false }   // groove ring around the label
                if d < 1.3 { on = false }              // spindle hole
                let a = atan2(sin(atan2(dy, dx) - glint), cos(atan2(dy, dx) - glint))
                if abs(a) < 0.45 && d > 5.8 { on = false }   // the light on the rim that turns
                guard on, let data = rep.bitmapData else { continue }   // the bitmap starts fully clear
                for sy in 0..<k {
                    for sx in 0..<k { data[(y * k + sy) * rep.bytesPerRow + (x * k + sx) * 4 + 3] = 255 }   // opaque black
                }
            }
        }
        let image = NSImage(size: NSSize(width: n, height: n))
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction("Bigger", key: "=") { [unowned self] in self.setScale(self.scale + 1) })
        menu.addItem(MenuAction("Smaller", key: "-") { [unowned self] in self.setScale(self.scale - 1) })
        let size = NSMenuItem(title: "Size: \(scale)x on this screen", action: nil, keyEquivalent: "")
        size.isEnabled = false
        menu.addItem(size)
        menu.addItem(MenuAction("Bring Window Here") { [unowned self] in self.summon(move: true) })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Mini mode", checked: mini) { [unowned self] in self.setMini(!self.mini) })
        let styles = NSMenu()
        let styleNames = ["album": "Album colors", "wood": "Wood", "chrome": "Chrome", "black": "Black"]
        for name in turntableStyles {
            styles.addItem(MenuAction(styleNames[name] ?? name, checked: style == name) { [unowned self] in self.setStyle(name) })
        }
        let styleItem = NSMenuItem(title: "Turntable", action: nil, keyEquivalent: "")
        styleItem.submenu = styles
        menu.addItem(styleItem)
        menu.addItem(.separator())
        menu.addItem(MenuAction("Sounds off", checked: crackle == "off") { [unowned self] in self.setCrackle("off") })
        menu.addItem(MenuAction("Sounds soft", checked: crackle == "soft") { [unowned self] in self.setCrackle("soft") })
        menu.addItem(MenuAction("Sounds loud", checked: crackle == "loud") { [unowned self] in self.setCrackle("loud") })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Keep on top", checked: keepOnTop) { [unowned self] in self.setKeepOnTop(!self.keepOnTop) })
        let login = SMAppService.mainApp.status
        menu.addItem(MenuAction(login == .requiresApproval ? "Open at login (approve in Settings)" : "Open at login",
                                checked: login == .enabled) { [unowned self] in self.toggleOpenAtLogin() })
        menu.addItem(MenuAction("Menu bar mode", checked: menuBar) { [unowned self] in self.setMenuBar(!self.menuBar) })
        menu.addItem(.separator())
        if spotifyWeb.isConnected {
            menu.addItem(MenuAction("Disconnect likes") { [unowned self] in self.spotifyWeb.disconnect() })
        } else {
            menu.addItem(MenuAction("Connect Spotify for likes…") { [unowned self] in self.showLikeSetup() })
        }
        menu.addItem(MenuAction("Open Spotify") { [unowned self] in self.openSpotify() })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Quit Vinyl") { NSApp.terminate(nil) })
        return menu
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Vinyl", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Vinyl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let viewMenu = NSMenu(title: "Player")
        viewMenu.delegate = self
        viewItem.submenu = viewMenu
        menuNeedsUpdate(viewMenu)   // filled now so its shortcuts work before it is first opened
        NSApp.mainMenu = main
    }
}

extension AppDelegate: NSMenuDelegate {
    // The Player menu in the menu bar mirrors the right-click menu, rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in makeMenu().items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// In menu bar mode there is no Dock icon from the start.
app.setActivationPolicy(UserDefaults.standard.bool(forKey: "menuBar") ? .accessory : .regular)
app.run()
