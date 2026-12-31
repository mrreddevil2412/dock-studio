import AppKit
import SwiftUI

@main enum Main {
    static func main() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--guard"), a.count > i + 1, let p = pid_t(a[i + 1]) { SystemDock.runGuard(p) }
        if let i = a.firstIndex(of: "--scene-sheet") { MainActor.assumeIsolated { SceneSheet.write(a[i + 1], Double(a[i + 2])!, a[(i + 3)...].compactMap(ThemeID.init)) }; return }
        if let i = a.firstIndex(of: "--pet-panel") { MainActor.assumeIsolated { SceneSheet.panel(a[i + 1]) }; return }
        if let i = a.firstIndex(of: "--tile-sheet") { MainActor.assumeIsolated { TileSheet.write(a[i + 1], ThemeID(rawValue: a[i + 2])!) }; return }
        if let i = a.firstIndex(of: "--promo") { MainActor.assumeIsolated { Promo.dock(a[i + 1], ThemeID(rawValue: a[i + 2])!, Double(a[i + 3])!, Double(a[i + 4])!, Double(a[i + 5])!, a.count > i + 6 ? a[i + 6] : "") }; return }
        if let i = a.firstIndex(of: "--promo-film") { MainActor.assumeIsolated { Promo.film(a[i + 1], ThemeID(rawValue: a[i + 2])!, Double(a[i + 3])!, Double(a[i + 4])!, Double(a[i + 5])!, Double(a[i + 6])!, a.count > i + 7 ? a[i + 7] : "") }; return }
        if let i = a.firstIndex(of: "--promo-tile") { MainActor.assumeIsolated { Promo.tile(a[i + 1], ThemeID(rawValue: a[i + 2])!, a[i + 3], Double(a[i + 4])!) }; return }
        if let i = a.firstIndex(of: "--promo-pet") { MainActor.assumeIsolated { Promo.pet(a[i + 1], PetKind(rawValue: a[i + 2])!, a[i + 3], Double(a[i + 4])!) }; return }
        if let i = a.firstIndex(of: "--swatches") { MainActor.assumeIsolated { SceneSheet.swatches(a[i + 1]) }; return }
        if let i = a.firstIndex(of: "--art-sheet") { MainActor.assumeIsolated { ArtSheet.write(a[i + 1], Double(a[i + 2])!, extra: a.count > i + 3) }; return }
        if let i = a.firstIndex(of: "--pet-sheet") { MainActor.assumeIsolated { CritterSheet.write(a[i + 1], Double(a[i + 2])!, a.count > i + 3 ? a[(i + 3)...].compactMap(PetKind.init) : PetKind.allCases) }; return }
        if a.contains("--can-capture") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }
        if a.contains("--restore-dock") { SystemDock.restore(); return }
        if a.contains("--hide-dock-test") { print(SystemDock.hide()); return }
        let app = NSApplication.shared
        if let i = a.firstIndex(of: "--badges"), a.count > i + 1 { try? Apps.badgeReport().write(toFile: a[i + 1], atomically: true, encoding: .utf8); return }
        if a.contains("--backdrops") { // đo thời gian vẽ nền từng giao diện
            let only = ProcessInfo.processInfo.environment["BEN_ONLY"]
            for t in ThemeID.allCases where only == nil || only!.split(separator: ",").contains(Substring(t.rawValue)) { var o = t.rawValue
                for w in [true, false] { Backdrop.purge(); let q = CACurrentMediaTime(); _ = Backdrop.image(t, 1, 72, wide: w); o += String(format: " %.0f", (CACurrentMediaTime() - q) * 1000) }
                if let d = ProcessInfo.processInfo.environment["BEN_OUT"] { for tiled in [true, false] { if let c = Backdrop.shot(t, 1, 72, 3400, tiled: tiled) { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(d)/\(t.rawValue)-\(tiled).png")) } } }
                print(o); fflush(stdout) }
            return
        }
        if a.contains("--login-status") { print(SystemDock.loginStatus == .on); return }
        if let i = a.firstIndex(of: "--icon"), a.count > i + 1 { AppIcon.write(a[i + 1]); return }
        app.setActivationPolicy(.accessory)
        Pulse.start(); app.delegate = AppDelegate.shared
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let shared = AppDelegate()
    private(set) var docks: [DockController] = []
    private var item: NSStatusItem!
    private var settings: NSWindow?, welcome: NSWindow?
    private let nav = SettingsNav()
    private var monitors: [Any] = []
    private var timers: [Timer] = []
    private var term: DispatchSourceSignal?
    /// Lúc nào cửa sổ của app cần dock hiện để xem kết quả: màn chào, chọn giao diện, sắp xếp tiện ích.
    /// Các mục khác không ép, để chọn Né hay Tự ẩn là thấy ngay dock ẩn đi.
    var windowOpen: Bool { welcome?.isVisible == true || settings?.isVisible == true && settings?.isMiniaturized == false && (pretendActive ?? NSApp.isActive) && (nav.tab == .look || nav.tab == .widgets) }
    private var pretendActive: Bool?       // chỉ dùng trong bài tự kiểm tra

    func applicationDidFinishLaunching(_ n: Notification) {
        let me = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-").filter { $0.processIdentifier != getpid() && $0.activationPolicy != .prohibited }
        if ProcessInfo.processInfo.environment["BEN_HOME"] == nil, let o = me.first { o.bring(); exit(0) }

        signal(SIGTERM, SIG_IGN)
        term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main); term?.setEventHandler { RunLoop.main.perform { NSApp.terminate(nil) } /* ngoài hàng đợi chính, để còn chờ được video chốt tệp */ }; term?.resume()
        Pulse.at("đọc cấu hình"); let store = Store.shared; Pulse.lighten(&store.config)
        Pulse.at("ẩn Dock macOS"); if store.config.replaceDock { SystemDock.hide() } else { SystemDock.restore() }
        Pulse.at("dựng dock"); Pulse.remember(); buildDocks(); Pulse.at("thanh menu"); buildMenuBar()
        var lastKey = key(), lastScreens = store.config.allScreens, lastWs = store.ws, lastLook = "\(store.config.theme) \(store.config.iconSize)"
        store.onChange = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if store.config.allScreens != lastScreens { lastScreens = store.config.allScreens; self.buildDocks() }
                let look = "\(store.config.theme) \(store.config.iconSize)"; if look != lastLook { lastLook = look; self.purgeSoon() }
                let k = self.key(); if k != lastKey { lastKey = k
                    let w = store.ws, same = w.id == lastWs.id && (w.widgets != lastWs.widgets || w.spans != lastWs.spans); lastWs = w
                    withAnimation(same && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .snappy(duration: 0.26) : nil) { self.docks.forEach { $0.rebuild() } }; self.refreshWidgets() }
                self.docks.forEach { $0.checkCover(); $0.sync() }
            }
        }
        Pulse.at("thú và app đang mở"); Pets.shared.wakeUp(); observeRunning()

        let move: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: move) { [weak self] _ in self?.moved() } as Any,
            NSEvent.addLocalMonitorForEvents(matching: move) { [weak self] e in self?.moved(); return e } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.docks.forEach { $0.checkCover() } } } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in guard let self, !self.fakeMouse else { return }; Popup.shared.outsideClick(nil); let p = NSEvent.mouseLocation; self.docks.forEach { $0.clickedAway(p) } } as Any,
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in Popup.shared.outsideClick(e.window); if e.window?.styleMask.contains(.titled) == true { let p = NSEvent.mouseLocation; self?.docks.forEach { $0.clickedAway(p) } }; return e } as Any,
        ]
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.buildDocks() }
        let wc = NSWorkspace.shared.notificationCenter
        for x in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] { wc.addObserver(forName: x, object: nil, queue: .main) { [weak self] _ in
            self?.docks.forEach { $0.checkCover() }; for d in [0.05, 0.25] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { self?.docks.forEach { $0.checkCover() } } }
        } }

        for x in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] { NotificationCenter.default.addObserver(forName: x, object: nil, queue: .main) { [weak self] _ in self?.docks.forEach { $0.checkCover(); $0.sync() } } }
        wc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            // Chuyển sang app khác thì đóng bảng đang mở, nếu không dock bị giữ lại mãi.
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a.processIdentifier != getpid(), a.activationPolicy == .regular { Popup.shared.close() }
        }
        var healed = Date.distantPast
        Pulse.at("tìm Dock macOS"); _ = Motion.watch; watchTab(); SystemDock.findBar()
        every(0.7) { [weak self] in guard let self else { return }; self.docks.forEach { $0.settle(); $0.checkCover(); $0.checkPointer() }; if ProcessInfo.processInfo.environment["BEN_SELFTEST"] == nil { Room.shared.tick(self.docks) } }
        every(3) {
            // Dock macOS bị trả lại ngoài ý muốn thì ẩn lại.
            if store.config.replaceDock, !SystemDock.isHidden, Date().timeIntervalSince(healed) > 30 { healed = Date(); SystemDock.hide() }
            SystemDock.findBar()
        }
        every(0.2) { [weak self] in guard self?.fakeMouse == false else { return }; let o = SystemDock.barShowing; self?.docks.forEach { if $0.overview != o { $0.overview = o } } }
        every(2) { if self.uses(.system) { SystemStats.shared.tick() } }
        every(2) { if self.uses(.music), !self.fakeMouse || ProcessInfo.processInfo.environment["BEN_MEDIA"] == "nghe" { let a = CACurrentMediaTime(); Music.shared.listen(); if ProcessInfo.processInfo.environment["BEN_LOG"] != nil { print("NGHE", String(format: "%.2f ms", (CACurrentMediaTime() - a) * 1000), Music.shared.title, Music.shared.playing, Music.shared.source?.name ?? ""); fflush(stdout) } } }
        every(0.8) { if self.uses(.clipboard) { Clipboard.shared.tick() } }
        every(60) { Updater.shared.tick() }; DispatchQueue.main.asyncAfter(deadline: .now() + 20) { Updater.shared.tick() }
        every(30) { [weak self] in self?.refreshWidgets(); Trash.shared.tick(); Agenda.shared.reload(); self?.docks.forEach { $0.minuteTick() } }
        Pulse.at("tiện ích, thùng rác, nhạc"); refreshWidgets(); Trash.shared.tick(); _ = Music.shared; Apps.shared.onRing = { [weak self] p in self?.docks.forEach { $0.ring(p) } }; Apps.shared.onFront = { [weak self] p in self?.docks.forEach { $0.calm(p) } }
        Apps.shared.setBadges(store.config.badges)
        Focus.shared.onFinish = { [weak self] in
            guard let c = self?.docks.first, let s = c.slot(id: "w:focus") else { return }
            Popup.shared.show(.widget(.focus), c, s); c.splash(s.id)
        }
        HotKeys.onNext = { Store.shared.nextWorkspace() }
        HotKeys.onNumber = { i in let w = Store.shared.config.workspaces; if i < w.count { Store.shared.config.current = w[i].id } }
        HotKeys.onAction = { i in
            switch i {
            case 0: Capture.shared.shot(.region)
            case 1: Capture.shared.on ? Capture.shared.stop() : Capture.shared.record(.full)
            default: Voice.shared.toggle() }
        }
        HotKeys.install()
        Pulse.at("màn chào"); if !store.config.welcomed { openWelcome() }
        Pulse.at("đã mở xong"); DispatchQueue.main.async { Pulse.settled() }
        if ProcessInfo.processInfo.environment["BEN_MODAL"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { let a = NSAlert(); a.messageText = "Thử hộp thoại để lâu"; a.runModal() } }
        if let h = ProcessInfo.processInfo.environment["BEN_HANG"].flatMap(Double.init) { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Pulse.at("kẹt giả để thử"); Thread.sleep(forTimeInterval: h) } }
        let args = CommandLine.arguments
        if args.contains("--relaunch-test") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.relaunch("capture") } }
        if let i = args.firstIndex(of: "--panel"), args.count > i + 1, let k = WidgetKind(rawValue: args[i + 1]) { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.show(k) } }
        let env = ProcessInfo.processInfo.environment
        if env["BEN_ASK"] != nil { Task { @MainActor in await Updater.shared.check(); print("HOI", Updater.shared.step, Updater.shared.notes.count); fflush(stdout); AskWindow.shared.show(front: false)
            if let k = ["ngay": "\r", "sau": "\u{1b}"][env["BEN_ASK"]!] { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { AskWindow.shared.press(k) }; DispatchQueue.main.asyncAfter(deadline: .now() + 8) { print("BUOC CAP NHAT", Updater.shared.step); fflush(stdout) } } } }
        if env["BEN_UPDATE"] != nil { Task { @MainActor in let u = Updater.shared; print("BAN", Updater.current, "tu cai:", u.canInstall); await u.check(); print("HOI", u.step); await u.load(); print("TAI", u.step); fflush(stdout); if env["BEN_UPDATE"] == "cai" { u.install() } else { exit(0) } } }
        if let t = env["BEN_SNDTEST"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.soundTest(t) } }
        if let id = env["BEN_MOUSE"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if let c = self.docks.first, let s = c.slot(id: id) { c.pointer(NSPoint(x: c.panel.frame.minX + s.x + s.w / 2, y: c.panel.frame.minY + 35)) } } }
        if env["BEN_LOG"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { for w in NSApp.windows where w.isVisible && w.frame.height > 60 { print("WIN", w.windowNumber, w.title); fflush(stdout) } } }
        if let p = env["BEN_PET"] { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { for a in Pets.shared.actors { switch p { case "eat": Pets.shared.feed(a.id); case "play": Pets.shared.play(a.id); case let q where q.contains(","): if a === Pets.shared.actors[0] { for (i, x) in q.split(separator: ",").enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 6) { print("CHOI", x); fflush(stdout); switch x { case "eat": Pets.shared.feed(a.id); case "love": Pets.shared.stroke(a.id); default: if let k = PlayKind(rawValue: String(x)) { Pets.shared.play(a.id, k) } } } } }; case "sleep": Pets.shared.nap(a.id); case "love": Pets.shared.stroke(a.id); default: break } } } }
        if env["BEN_FPS"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { guard let c = self.docks.first else { return }; let n = c.frames, m = c.state.frame, u = clock(); c.worst = 0; c.slow = 0; DispatchQueue.main.asyncAfter(deadline: .now() + 6) { print(String(format: "nhịp %.0f, vẽ %.0f hình/giây, CPU %.1f%%, khung chậm nhất %.0f ms, %d khung trễ", Double(c.frames - n) / 6, Double(c.state.frame - m) / 6, Double(clock() - u) / 1e6 / 6 * 100, c.worst * 1000, c.slow)); fflush(stdout) } } }
        if let r = env["BEN_RING"] { for d in [2, 4.2, 7.7] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { self.docks.first?.pointer(NSPoint(x: 5, y: 900)); Apps.shared.badges[r] = "3"; self.docks.forEach { $0.ring(r) }; for p in self.docks.flatMap(\.pops) { print("NHAY", p.windowNumber, p.frame); fflush(stdout) } } } }
        if env["BEN_RECTEST"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.recTest() } }
        if env["BEN_FAKEREC"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { Capture.shared.since = Date(); Voice.shared.since = Date(); Voice.shared.levels = (0..<48).map { 0.15 + 0.8 * Ben.hash($0) } } }
        if env["BEN_SHOTRECT"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Capture.shared.shot(.full) } }
        if env["BEN_PICKTEST"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { RegionPicker.selfTest() } }
        if env["BEN_SOAK"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.soak() } }
        if env["BEN_KEO"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.dragDemo() } }
        if env["BEN_SELFTEST"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.selfTest() } }
        if env["BEN_ARRANGE"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { guard let c = self.docks.first, let s = c.slot(id: "w:weather") else { return }
            let d = env["BEN_ARRANGE"] == "in"; Arranger.shared.editing = true; Arranger.shared.begin(.focus, NSPoint(x: c.panel.frame.midX, y: 500), fromDock: false); Arranger.shared.move(d ? c.screenPoint(CGPoint(x: s.x + s.w / 2 + 6, y: 40)) : NSPoint(x: c.panel.frame.midX, y: 500)) } }
        // Bấm thử vào bảng đang mở, toạ độ tính từ góc trên trái.
        if let t = env["BEN_PRESS"]?.split(separator: ",").compactMap({ Double($0) }), t.count == 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.level.rawValue == 101 }) else { print("không có bảng"); fflush(stdout); return }
            for (k, d) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.12)] { DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                if let e = NSEvent.mouseEvent(with: k, location: CGPoint(x: t[0], y: w.frame.height - t[1]), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { w.sendEvent(e) }
                if k == .leftMouseUp { print("đã bấm, key:", w.isKeyWindow, "bảng còn:", w.isVisible); fflush(stdout) } } }
        } }
        if let t = env["BEN_MEDIA"], t.contains("http") { Music.shared.demo(t) }
        if env["BEN_LOG"] == "menu" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { for r in Apps.shared.running { let t = CACurrentMediaTime(), m = self.docks[0].menu(self.docks[0].slot(id: "a:" + r.path)); let n = Apps.shared.windows(r.pid).count   // không in tên cửa sổ
            print("MENU", Apps.shared.name(r.path), String(format: "%.0f ms", (CACurrentMediaTime() - t) * 1000), "|", m.items.dropFirst(min(12, n)).map { $0.isSeparatorItem ? "—" : $0.title + ($0.submenu != nil ? " ▸" : "") + ($0.isEnabled ? "" : " (tắt)") }.joined(separator: " · "), "|", (m.items.first { $0.title == "Tất cả lệnh" }?.submenu?.items.map(\.title) ?? []).joined(separator: ",")) }; fflush(stdout) } }
        if let t = env["BEN_PRESS"] { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if let r = Apps.shared.running.first(where: { $0.path.hasSuffix(t) }), let i = self.docks[0].menu(self.docks[0].slot(id: "a:" + r.path)).items.first(where: { $0.title.hasPrefix("New ") }) { print("BAM", i.title); fflush(stdout); _ = i.target?.perform(i.action, with: i) } } }
        if let t = env["BEN_OPEN"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.debugOpen(t) } }
    }
    /// Đang quay hay ghi âm mà thoát thì chốt tệp xong mới thoát.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard Capture.shared.on || Voice.shared.on else { return .terminateNow }
        Voice.shared.stop { if Capture.shared.on { Capture.shared.stop { NSApp.reply(toApplicationShouldTerminate: true) } } else { NSApp.reply(toApplicationShouldTerminate: true) } }
        return .terminateLater
    }
    func recordingChanged() {
        let on = Capture.shared.on || Voice.shared.on
        item?.button?.image = NSImage(systemSymbolName: on ? "record.circle.fill" : "dock.rectangle", accessibilityDescription: on ? "Dock Studio đang ghi" : "Dock Studio")
        item?.button?.contentTintColor = on ? .systemRed : nil
    }
    func show(_ k: WidgetKind, key: Bool = false) {
        guard let c = docks.first, let s = c.slot(id: "w:" + k.rawValue) ?? c.state.slots.first else { return }
        Popup.shared.show(.widget(k), c, s, key: key)
    }
    private func watchTab() { withObservationTracking { _ = nav.tab } onChange: { [weak self] in DispatchQueue.main.async { self?.docks.forEach { $0.sync() }; self?.watchTab() } } }
    private var purge: DispatchWorkItem?
    /// Bỏ ảnh vẽ sẵn của theme và cỡ cũ. Đợi một nhịp để lúc kéo thanh cỡ không phải vẽ lại liên tục.
    func purgeSoon() { purge?.cancel(); let w = DispatchWorkItem { Art.purge(); Backdrop.purge(); PetArt.purge(); malloc_zone_pressure_relief(nil, 0) }; purge = w; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w) }
    func syncDocks() { docks.forEach { $0.sync() }; if Arranger.shared.editing { refreshWidgets() } }
    var tileScale: Double { (docks.first?.state.k ?? 1) * Store.shared.config.iconSize / 46 }
    /// Dock nằm dưới con trỏ, nới thêm một khoảng phía trên cho dễ thả.
    func dock(at p: NSPoint) -> DockController? { docks.first { $0.dockRect.insetBy(dx: -30, dy: -30).offsetBy(dx: 0, dy: 10).contains(p) } }
    private var relaunching = false
    /// Mở lại app. Bản mới nhận luôn việc giữ Dock macOS nên không trả Dock giữa chừng.
    func relaunch(_ panel: String? = nil) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; open \"$0\" ${2:+--args --panel $2}", Bundle.main.bundlePath, "\(getpid())", panel ?? ""]
        if ProcessInfo.processInfo.environment["BEN_HOME"] == nil { guard (try? p.run()) != nil else { return } }      // lúc thử thì chỉ thoát, không mở app thật
        relaunching = true; NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ n: Notification) { Store.shared.saveNow(); if !relaunching { SystemDock.restore() } }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { openSettings(); return false }

    private func every(_ t: Double, _ f: @escaping () -> Void) { let x = Timer(timeInterval: t, repeats: true) { _ in f() }; x.tolerance = t * 0.2; RunLoop.main.add(x, forMode: .common); timers.append(x) }
    private func uses(_ k: WidgetKind) -> Bool { Store.shared.ws.widgets.contains(k) || Arranger.shared.editing && k != .clipboard }
    private func refreshWidgets() { if uses(.weather) { Weather.shared.tick() }; if uses(.system) { SystemStats.shared.tick() }; if uses(.quota), !fakeMouse || ProcessInfo.processInfo.environment["BEN_QUOTA"] != nil { Quota.shared.tick() } }
    let fakeMouse = ProcessInfo.processInfo.environment["BEN_MOUSE"] != nil
    private func moved() { if fakeMouse { return }; let p = NSEvent.mouseLocation; docks.forEach { $0.pointer(p) } }
    /// Những phần cấu hình làm đổi bố cục dock.
    private func key() -> String { let c = Store.shared.config, w = Store.shared.ws; return "\(c.current)|\(c.iconSize)|\(c.magnifyOn)|\(c.magnify)|\(c.showOtherRunning)|\(c.city.name)|\(w.apps)|\(w.folders)|\(w.widgets)|\((w.spans ?? [:]).sorted { $0.key < $1.key })" }
    private func observeRunning() {
        withObservationTracking { _ = Apps.shared.running } onChange: { [weak self] in
            DispatchQueue.main.async { self?.docks.forEach { $0.rebuild() }; self?.observeRunning() }
        }
    }
    private func buildDocks() {
        Popup.shared.close()
        let want = Store.shared.config.allScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        docks.forEach { $0.close() }
        docks = want.map(DockController.init)
        docks.first?.state.primary = true
    }

    private func buildMenuBar() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Dock Studio")
        let m = NSMenu(); m.delegate = self; item.menu = m
    }
    func setReplace(_ on: Bool) {
        if on { guard SystemDock.hide() else { NSSound.beep(); return }; SystemDock.setLogin(true) } else { SystemDock.restore() }
        Store.shared.config.replaceDock = on
    }

    func openSettings(_ t: Tab? = nil) {
        Popup.shared.close()
        if let t { nav.tab = t }
        if settings == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Cài đặt Dock Studio"; w.contentViewController = NSHostingController(rootView: SettingsView(nav: nav)); w.setContentSize(NSSize(width: 760, height: 600))
            w.isReleasedWhenClosed = false; w.delegate = self; w.center(); settings = w
        }
        Arranger.shared.editing = nav.tab == .widgets; front(); settings?.makeKeyAndOrderFront(nil); settings?.orderFrontRegardless(); docks.forEach { $0.sync() }
    }
    private func openWelcome() {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Dock Studio"; w.contentViewController = NSHostingController(rootView: WelcomeView { [weak w] in w?.close() })
        w.isReleasedWhenClosed = false; w.delegate = self; w.center(); welcome = w
        front(); w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
    }
    func windowWillClose(_ n: Notification) {
        if n.object as? NSWindow === settings { Arranger.shared.editing = false; let w = settings; settings = nil; purgeSoon(); DispatchQueue.main.async { w?.contentViewController = nil } }
        if n.object as? NSWindow === welcome { Store.shared.config.welcomed = true }
        DispatchQueue.main.async { self.docks.forEach { $0.sync() } }
    }
    /// BEN_KEO=1: tự cầm một app kéo qua lại trong 3 giây để xem và quay lại chuyển động.
    private func dragDemo() {
        guard let c = docks.first, let v = c.panel.contentView, Store.shared.ws.apps.count > 5 else { return }
        func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        let a = c.slot(id: "a:" + Store.shared.ws.apps[1])!, b = c.slot(id: "a:" + Store.shared.ws.apps[5])!, x0 = a.x + a.w / 2, x1 = b.x + b.w / 2 + 14, t0 = CACurrentMediaTime()
        v.mouseDown(with: ev(.leftMouseDown, CGPoint(x: x0, y: 35)))
        Timer.scheduledTimer(withTimeInterval: 1 / 120, repeats: true) { t in
            let u = min(1, (CACurrentMediaTime() - t0) / 1.3), e = u * u * (3 - 2 * u), p = CGPoint(x: x0 + (x1 - x0) * e, y: 35 + 34 * sin(min(1, u * 1.06) * .pi * 0.8))
            v.mouseDragged(with: ev(.leftMouseDragged, p)); if u >= 1 { t.invalidate(); v.mouseUp(with: ev(.leftMouseUp, p)) }
        }
    }
    /// Giả lập chuột trong chính cửa sổ dock để kiểm tra mà không đụng con trỏ thật.
    private func selfTest() {
        guard let c = docks.first, let v = c.panel.contentView else { return }
        func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: c.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func mid(_ p: String) -> CGPoint { let s = c.slot(id: "a:" + p)!; return CGPoint(x: s.x + s.w / 2, y: 35) }
        func check(_ n: String, _ ok: Bool) { print(ok ? "OK  " : "HONG", n); fflush(stdout) }
        welcome?.close()        // cửa sổ chào mừng giữ dock hiện, làm sai các bài thử ẩn
        if ProcessInfo.processInfo.environment["BEN_SELFTEST"] == "thu" { petTest(c, v, ev, check); print("HET"); fflush(stdout); return }
        let s = Store.shared, a = s.ws.apps
        v.mouseDown(with: ev(.leftMouseDown, mid(a[1])))
        for k in 1...6 { let p = mid(a[1]), q = mid(a[4]); v.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x + (q.x + 12 - p.x) * Double(k) / 6, y: 35))) }
        v.mouseUp(with: ev(.leftMouseUp, .zero))
        check("kéo đổi chỗ", s.ws.apps.firstIndex(of: a[1]) == 4 && s.ws.apps.count == a.count)
        if !Motion.reduced {
            let order = c.state.slots.map(\.id); c.rebuild()
            let moving = c.state.slips.values.filter { abs($0.x) > 10 }.count, flying = c.state.ghost?.mode == .landing, g0 = c.state.ghost?.x ?? 0
            var n = 0, over = 0.0, jump = 0.0, last = c.state.slips; while n < 240, c.glide(1 / 60) { n += 1; for (i, q) in c.state.slips { over = max(over, abs(q.x)); jump = max(jump, abs(q.x - (last[i]?.x ?? q.x))) }; last = c.state.slips }
            check("đổi chỗ thì các app trượt sang: \(moving) app, \(n) nhịp, nhanh nhất \(Int(jump)) điểm mỗi nhịp", order != c.state.slots.map(\.id) && moving >= 3 && flying && g0 != 0 && n > 12 && n < 90 && over < 80 && jump < 24)
            check("trượt xong về đúng chỗ, không còn gì dư", c.state.slips.isEmpty && c.state.ghost == nil && c.state.gone.isEmpty && abs(c.state.x0 + c.state.total / 2 - c.screen.frame.width / 2) < 1)
        }
        c.rebuild()
        v.mouseDown(with: ev(.leftMouseDown, mid(a[2]))); v.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: 600, y: 200))); v.mouseUp(with: ev(.leftMouseUp, .zero))
        check("kéo ra ngoài để bỏ ghim", !s.ws.apps.contains(a[2])); c.rebuild()
        if !Motion.reduced { let wide = c.state.total, shrinking = c.state.ghost?.mode == .leaving; var n = 0; while n < 240, c.glide(1 / 60) { n += 1 }; check("bỏ ghim thì biểu tượng thu nhỏ, dock khép lại dần", shrinking && c.state.ghost == nil && n > 10 && n < 90 && c.state.total <= wide) }
        check("thả ứng dụng vào để ghim", c.drop(mid(a[3]), [URL(fileURLWithPath: a[2])]) && s.ws.apps.contains(a[2])); c.rebuild()
        let x = c.slot(id: "ws")!, p = CGPoint(x: x.x + 5, y: 30)
        v.mouseDown(with: ev(.leftMouseDown, p)); v.mouseUp(with: ev(.leftMouseUp, p)); check("mở bảng", Popup.shared.isOpen)
        v.mouseDown(with: ev(.leftMouseDown, p)); v.mouseUp(with: ev(.leftMouseUp, p)); check("bấm lần nữa để đóng", !Popup.shared.isOpen)
        check("trình đơn ứng dụng", { let i = c.menu(c.slot(id: "a:" + a[3])).items; return i.contains { $0.submenu?.items.contains { $0.title == "Bỏ khỏi Dock" } == true } && !i.contains { $0.title.contains("Dock Studio") } }())
        let me = AXUIElementCreateApplication(getpid()), cmd = { (t: String, k: String, sub: Bool, on: Bool) in AppMenu.Cmd(title: t, key: k, enabled: on, marked: false, sub: sub ? me : nil, el: me) }
        check("lọc lệnh hay dùng của app", AppMenu.quick([cmd("New Tab", "T", false, true), cmd("New Window", "N", false, true), cmd("New Note", "", false, false), cmd("", "", false, true), cmd("Open File…", "O", false, true), cmd("Open Recent", "", true, true), cmd("Close Tab", "W", false, true)]).map(\.title) == ["New Tab", "New Window", "Open Recent"])
        let w = s.config.current; HotKeys.onNumber?(1); check("đổi không gian", s.config.current != w); HotKeys.onNext?()
        Focus.shared.start(); Focus.shared.toggle(); let l = Focus.shared.left; check("tạm dừng hẹn giờ", l > 1490 && Focus.shared.paused != nil); Focus.shared.stop()
        s.saveNow(); let d = try? Data(contentsOf: Store.dir.appendingPathComponent("config.json")); check("lưu cấu hình", d.flatMap { try? JSONDecoder().decode(Config.self, from: $0) }?.workspaces == s.config.workspaces)
        SystemStats.shared.tick(); Thread.sleep(forTimeInterval: 0.3); SystemStats.shared.tick(); let y = SystemStats.shared
        check("số liệu hệ thống cpu \(y.cpu) ram \(y.memUsed / y.memTotal) pin \(y.battery ?? -1)", y.cpu > 0 && y.memUsed > 0)
        bellTest(c, check); roomTest(check)
        arrangeTest(c, v, ev, check)
        openSettings(.widgets); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.galleryTest(c, v, ev, check) }
    }
    private func roomTest(_ check: (String, Bool) -> Void) {
        func t(_ y: Double, _ h: Double, on: Bool = true, _ q: (Double, Double)? = nil) -> Double? { Room.target(CGRect(x: 0, y: y, width: 900, height: h), floor: 1000, limit: 860, on: on, fitted: q.map { (bottom: $0.0, original: $0.1) }) }
        check("cửa sổ phóng to dừng trên dock", t(30, 970) == 860 && t(500, 492) == 860)
        check("cửa sổ ở trên, hoặc kéo quá đáy thì để yên", t(100, 700) == nil && t(100, 820) == nil && t(400, 700) == nil && t(700, 300) == nil)
        check("đổi giao diện hay chế độ thì cửa sổ theo", t(30, 800, (830, 1000)) == 860 && t(30, 830, (860, 1000)) == nil && t(30, 830, on: false, (860, 1000)) == 1000 && t(30, 970, on: false) == nil)
        let yt = Player.page("https://www.youtube.com/watch?v=jNQXAC9IVRw&t=3", "(12) Me at the zoo - YouTube"), sc = Player.page("https://soundcloud.com/forss/flickermood", "Stream Flickermood by Forss | Listen online for free on SoundCloud")
        check("đọc tên bài YouTube", yt?.title == "Me at the zoo" && yt?.site == "YouTube" && yt?.lookup?.hasSuffix("v=jNQXAC9IVRw") == true)
        check("đọc tên bài SoundCloud", sc?.title == "Flickermood" && sc?.artist == "Forss" && sc?.lookup != nil)
        check("phân biệt YouTube Music", Player.page("https://music.youtube.com/watch?v=jNQXAC9IVRw&list=RD", "Bài hát - YouTube Music").map { $0.site == "YouTube Music" && $0.title == "Bài hát" } == true)
        check("đọc Spotify trên web", Player.page("https://open.spotify.com/", "Bài • Ca sĩ").map { $0.title == "Bài" && $0.artist == "Ca sĩ" } == true)
        check("bỏ qua trang không phải nhạc, video", Player.page("https://mail.google.com/", "YouTube") == nil && Player.page("https://notyoutube.com/watch?v=jNQXAC9IVRw", "x") == nil && Player.page("https://youtube.com.evil.io/watch?v=jNQXAC9IVRw", "x") == nil)
        check("mã video lạ thì không hỏi ra ngoài", Player.page("https://www.youtube.com/watch?v=a%26b%3Dc%2F1234", "x")?.lookup == nil)
        let tabs = "true\thttps://www.youtube.com/\tYouTube\nfalse\thttps://www.youtube.com/watch?v=jNQXAC9IVRw\tMe at the zoo - YouTube\nfalse\thttps://vimeo.com/1\tPhim on Vimeo\n"
        // "tab" trong lời hỏi Chrome/Safari là tab trình duyệt, dùng nó để ngăn cột thì đọc hỏng.
        check("lời hỏi trình duyệt ngăn cột đúng cách", [false, true].allSatisfy { let t = Player.tabScript("com.google.Chrome", safari: $0); return t.contains("set sep to character id 9\ntell") && !t.contains("& tab &") })
        check("chọn tab có bài, giữ tab lần trước", Player.pick(tabs, last: "")?.page.title == "Me at the zoo" && Player.pick(tabs, last: "https://vimeo.com/1")?.page.title == "Phim" && Player.pick("", last: "") == nil)
        check("Firefox: đọc tên cửa sổ, bỏ cửa sổ riêng tư", Player.gecko("Me at the zoo - YouTube — Mozilla Firefox")?.title == "Me at the zoo" && Player.gecko("Me at the zoo - YouTube — Mozilla Firefox Private Browsing") == nil && Player.gecko("Hộp thư — Mozilla Firefox") == nil)
        check("tiến trình phụ quy về đúng trình duyệt", Player.owner("com.google.Chrome.helper", running: ["com.google.Chrome", "com.google.Chrome.helper", "com.google"]) == "com.google.Chrome" && Player.owner("com.anthropic.claudefordesktop.helper", running: ["com.anthropic.claudefordesktop", "com.anthropic.claudefordesktop.helper"]) == nil && Player.owner("com.apple.WebKit.GPU", running: []) == nil)
        let grouped = ThemeGroup.allCases.flatMap(\.ids)
        check("mỗi giao diện nằm đúng một nhóm", grouped.count == ThemeID.allCases.count && Set(grouped) == Set(ThemeID.allCases))
        let run = { (luck: Int) in (0..<300).map { n in stride(from: 0.0, to: Breath.turn, by: 0.5).compactMap { Breath.at((Double(n) + $0 / Breath.turn) * Breath.turn, luck: luck)?.kind }.first } }, b1 = run(11), b2 = run(12)
        check("cầu Rồng phun lửa, phun nước ngẫu nhiên", b1.filter { $0 == .fire }.count > 80 && b1.filter { $0 == .water }.count > 80 && b1.contains { $0 == nil } && b1 != b2 && zip(b1, b1.dropFirst()).contains { $0 == .fire && $1 == .fire } && zip(b1, b1.dropFirst()).contains { $0 == .fire && $1 == .water })
        check("lượt phun nào cũng tắt hẳn trước lượt sau", (0..<300).allSatisfy { Breath.at((Double($0) + 0.9999) * Breath.turn, luck: 11) == nil })
        check("cảnh cao thì chừa nhiều hơn", Room.gap(.full, Theme.all[.hanoi]!, 1, pets: 48) == 71 && Room.gap(.full, Theme.all[.kinh]!, 1, pets: 0) == 8 && Room.gap(.snug, Theme.all[.hanoi]!, 1, pets: 48) == 8 && abs(Room.gap(.behind, Theme.all[.hanoi]!, 32.0 / 46, pets: 48) - 12) < 0.01 && Room.gap(.behind, Theme.all[.kinh]!, 1, pets: 48) == 8)
    }
    private func bellTest(_ c: DockController, _ check: (String, Bool) -> Void) {
        func f(_ a: [String: String], _ b: [String: String], _ skip: String = "") -> [String] { Bell.fresh(a, b) { $0 == skip } }
        check("số tăng thì nhảy", f(["a": "1", "b": "2"], ["a": "2", "b": "2"]) == ["a"] && f([:], ["a": "1"]) == ["a"] && f([:], ["a": "•"]) == ["a"] && f(["a": "9"], ["a": "10"]) == ["a"])
        check("số giảm, giữ nguyên hoặc mất thì thôi", f(["a": "5", "b": "3", "c": "1"], ["a": "4", "b": "3"]).isEmpty && f(["a": "1.200"], ["a": "1.199"]).isEmpty)
        check("app đang dùng thì không nhảy", f(["a": "1"], ["a": "2"], "a").isEmpty)
        let A = Apps.shared, old = A.onRing, keep = A.badges, p = Store.finder, now = Date(); var got: [String] = []; A.onRing = { got.append($0) }; let front = A.frontPID; A.frontPID = 0
        A.took([p: "3"], 1, at: now); A.took([p: "4"], 1, at: now.addingTimeInterval(5)); check("lần đọc đầu không nhảy", got.isEmpty)
        A.took([p: "5"], 1, at: now.addingTimeInterval(20)); check("có thông báo mới thì nhảy", got == [p])
        A.took([:], 2, at: now.addingTimeInterval(22)); A.took([p: "5"], 2, at: now.addingTimeInterval(24)); check("Dock macOS khởi động lại không nhảy", got == [p])
        Store.shared.config.ring = false; A.took([p: "9"], 2, at: now.addingTimeInterval(60)); check("tắt trong Cài đặt thì không nhảy", got == [p]); Store.shared.config.ring = true
        A.onRing = old; A.badges = keep; A.frontPID = front
    }
    private func arrangeTest(_ c: DockController, _ v: NSView, _ ev: (NSEvent.EventType, CGPoint) -> NSEvent, _ check: (String, Bool) -> Void) {
        let s = Store.shared, a = Arranger.shared; s.ws.widgets = [.clock, .weather, .system]; s.ws.spans = nil; c.rebuild()
        func mid(_ k: WidgetKind) -> CGPoint { let x = c.slot(id: "w:" + k.rawValue)!; return CGPoint(x: x.x + x.w / 2, y: 35) }
        func go(_ p: CGPoint) { a.move(c.screenPoint(p)); c.rebuild() }
        a.begin(.focus, NSPoint(x: c.panel.frame.midX, y: 700), fromDock: false); check("chưa tới dock thì chưa thêm", !s.ws.widgets.contains(.focus) && !a.over)
        go(CGPoint(x: mid(.weather).x + 8, y: 35)); check("kéo vào giữa hai thẻ", s.ws.widgets == [.clock, .weather, .focus, .system] && c.slot(id: "w:focus") != nil)
        let w1 = s.ws.widgets; for _ in 0..<5 { go(mid(.focus)) }; check("giữ yên không nhảy qua lại", s.ws.widgets == w1)
        a.end(c.screenPoint(mid(.focus))); c.rebuild(); check("thả thì ở lại", s.ws.widgets.contains(.focus) && a.kind == nil)
        a.begin(.pet, c.screenPoint(mid(.clock)), fromDock: false); go(mid(.clock)); a.cancel(); c.rebuild(); check("Esc trả lại như cũ", s.ws.widgets == w1)
        var p = mid(.clock); v.mouseDown(with: ev(.leftMouseDown, p)); let q = mid(.system)
        for i in 1...8 { v.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x + (q.x + 40 - p.x) * Double(i) / 8, y: 35))); c.rebuild() }
        v.mouseUp(with: ev(.leftMouseUp, CGPoint(x: q.x + 40, y: 35))); c.rebuild(); check("đổi chỗ trên dock", s.ws.widgets == [.weather, .focus, .system, .clock])
        p = mid(.weather); v.mouseDown(with: ev(.leftMouseDown, p)); v.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x, y: 230))); v.mouseUp(with: ev(.leftMouseUp, CGPoint(x: p.x, y: 230))); c.rebuild()
        check("kéo ra ngoài để bỏ", s.ws.widgets == [.focus, .system, .clock])
        var ok = true; for k in WidgetKind.allCases { s.ws.widgets = [k]; var last = 0.0; for n in k.sizes { s.ws.setSpan(k, n); c.rebuild(); let w = c.slot(id: "w:" + k.rawValue)!.w; ok = ok && w > last; last = w } }; check("mọi cỡ đều đổi bề rộng", ok)
        s.ws.widgets = [.music]; s.ws.setSpan(.music, 1); c.rebuild(); p = mid(.music); v.mouseDown(with: ev(.leftMouseDown, p)); v.mouseUp(with: ev(.leftMouseUp, p)); check("thẻ 1×1 bấm mở bảng", Popup.shared.isOpen); Popup.shared.close()
        let old = #"{"id":"x","name":"a","symbol":"star","apps":[],"folders":[],"widgets":["music"]}"#; check("đọc cấu hình cũ", (try? JSONDecoder().decode(Workspace.self, from: Data(old.utf8)))?.span(.music) == 3)
        s.ws.widgets = [.music, .pet]; s.ws.spans = nil; c.rebuild()
        let l = [(17, 2, 2026), (6, 2, 2027), (25, 7, 2025), (31, 12, 2026)].map { Lunar.of(day: $0.0, month: $0.1, year: $0.2) }
        check("âm lịch: Tết 2026, Tết 2027, tháng sáu nhuận, hôm 31/12/2026", l.map { "\($0.day)/\($0.month)\($0.leap ? "n" : "")" } == ["1/1", "1/1", "1/6n", "23/11"])
        quotaTest(check); paceTest(check); steadyTest(c, check)
    }
    private func quotaTest(_ check: (String, Bool) -> Void) {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Saigon")!
        let now = c.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 13))!, z = "(Asia/Saigon)"
        let w = Quota.readClaude("You are currently using your subscription\n\nCurrent session: 12% used · resets 3:30pm \(z)\nCurrent week (all models): 45.5% used · resets Jan 3 at 9am \(z)\nCurrent week (Sonnet only): 3% used\n\nLast 24h", now: now)
        check("hạn mức Claude: đọc ba dòng", w.map(\.name) == ["Phiên 5 giờ", "Tuần này", "Tuần này, Sonnet"] && w.map(\.used) == [12, 45.5, 3])
        check("hạn mức Claude: giờ làm mới", w.first?.resets == now + 9000 && w[1].resets == c.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 9)) && w[2].resets == nil)
        check("hạn mức Claude: chưa đăng nhập thì trống", Quota.readClaude("Estimated cost:        $0.0000\nUsage:                 0 input, 0 output").isEmpty)
        let j = try! JSONSerialization.jsonObject(with: Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":6,"windowDurationMins":300,"resetsAt":1798875117},"secondary":{"usedPercent":71,"windowDurationMins":10080,"resetsAt":1798975117}}}}"#.utf8)) as! [String: Any], q = Quota.readCodex(j)
        check("hạn mức Codex", q.kind == .ok && q.windows.map(\.name) == ["Phiên 5 giờ", "Tuần này"] && q.tight(now)?.used == 71 && q.tight(Date(timeIntervalSince1970: 1_799_000_000)) == nil)
        check("hạn mức Codex: chưa đăng nhập", Quota.readCodex(["error": ["message": "Not logged in"]]).kind == .signedOut)
    }
    private func paceTest(_ check: (String, Bool) -> Void) {
        var p = Pace(), t = 0.0; for _ in 0..<400 { t += 0.0166; p.tick(0.0166, t, mode: .auto) }; check("máy kịp thì giữ 60 hình", !p.half)
        for _ in 0..<400 { t += 0.04; p.tick(0.04, t, mode: .auto) }; check("chỉ máy Intel mới tự xuống 30", p.half == Machine.intel)
        var cu = Config(); check("mặc định: có bản mới thì hỏi", cu.updates == .ask && AskWindow.due("9.0", cu))
        cu.laterVersion = "9.0"; cu.laterUntil = Date().timeIntervalSince1970 + 60; check("bấm Để sau thì chưa hỏi lại bản đó", !AskWindow.due("9.0", cu) && AskWindow.due("9.1", cu))
        cu.laterUntil = 0; check("quá ba ngày thì hỏi lại", AskWindow.due("9.0", cu))
        cu.updates = .auto; check("tự cập nhật thì không hỏi", !AskWindow.due("9.0", cu) && cu.autoUpdate); cu.updates = .off; check("tắt kiểm tra thì không hỏi", !AskWindow.due("9.0", cu) && !cu.autoUpdate)
        let nl = NoteLine.read([("9.1", "**Mới**\n\n- Một `mã`\n- Hai\n\n## Cài đặt\n\n1. Bỏ"), ("9.0", "Chữ thường\n\nSHA-256: x")]); check("đọc ghi chú phát hành", nl.map(\.kind) == [.version, .head, .item, .item, .version, .text] && nl[1].text == "Mới")
        p.tick(0.04, t, mode: .full); check("chọn luôn 60 thì không xuống", !p.half); p.tick(0.01, t, mode: .calm); check("chọn 30 thì xuống", p.half)
    }
    /// Dock cũ bị gọi lên bao nhiêu lần thì dock này vẫn đứng yên từng điểm ảnh.
    private func steadyTest(_ c: DockController, _ check: (String, Bool) -> Void) {
        let f = c.panel.frame, r = c.dockRect
        c.overview = true; let a = c.panel.frame == f && c.dockRect == r; c.settle(); c.overview = false
        check("Dock cũ hiện lên thì dock không xê dịch", a && c.panel.frame == f && c.dockRect == r)
        check("dock nằm đúng điểm ảnh", [f.minX, f.minY, r.minY].allSatisfy { abs($0 * 2 - ($0 * 2).rounded()) < 0.001 })
        c.panel.setFrame(f.offsetBy(dx: 0, dy: 1), display: true); c.settle(); check("bị đẩy lệch 1 điểm thì về lại chỗ", c.panel.frame == f)
    }
    /// Kéo từ bảng chọn thật: tìm thẻ dưới con trỏ rồi gửi chuỗi chuột vào nó.
    private func galleryTest(_ c: DockController, _ v: NSView, _ ev: (NSEvent.EventType, CGPoint) -> NSEvent, _ check: @escaping (String, Bool) -> Void) {
        guard let w = settings, let root = w.contentView else { check("mở bảng chọn", false); return }
        func all(_ x: NSView) -> [DragSource.Handle] { (x as? DragSource.Handle).map { [$0] } ?? x.subviews.flatMap(all) }
        let hs = all(root); check("bảng chọn có thẻ để kéo", Arranger.shared.editing && hs.count >= 4)
        guard let h = hs.first(where: { $0.kind == .clock }) else { check("thấy thẻ đồng hồ", false); return }
        let m = h.convert(CGPoint(x: h.bounds.midX, y: h.bounds.midY), to: nil), hit = root.hitTest(root.superview!.convert(m, from: nil)); check("con trỏ chạm đúng thẻ", hit === h)
        let s = Store.shared; s.ws.widgets = [.weather]; c.rebuild(); let t = c.slot(id: "w:weather")!, q = w.convertPoint(fromScreen: c.screenPoint(CGPoint(x: t.x + 4, y: 35)))
        func e(_ k: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        h.mouseDown(with: e(.leftMouseDown, m)); for i in 1...6 { let r = Double(i) / 6; h.mouseDragged(with: e(.leftMouseDragged, CGPoint(x: m.x + (q.x - m.x) * r, y: m.y + (q.y - m.y) * r))) }; h.mouseUp(with: e(.leftMouseUp, q)); c.rebuild()
        check("kéo từ bảng chọn xuống dock", s.ws.widgets == [.clock, .weather])
        let x = c.slot(id: "w:clock")!, p = CGPoint(x: x.x + 8, y: DockController.margin + c.state.height - 10); v.mouseDown(with: ev(.leftMouseDown, p)); v.mouseUp(with: ev(.leftMouseUp, p)); check("bấm dấu trừ để bỏ", s.ws.widgets == [.weather])
        w.close(); check("đóng bảng thì thôi sắp xếp", !Arranger.shared.editing)
        hideTest(c, check)
    }
    /// Dock bị dựng lại trong lúc menu chuột phải đang mở thì không được văng.
    private func menuTest(_ check: (String, Bool) -> Void) {
        weak var old = docks.first
        guard let w = old?.panel, let v = w.contentView else { check("menu chuột phải", false); return }
        var opened = false
        let o = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            opened = true; let m = n.object as? NSMenu
            for (d, f) in [(0.2, { self.buildDocks() }), (0.5, { m?.cancelTrackingWithoutAnimation() })] as [(Double, () -> Void)] { RunLoop.main.add(Timer(timeInterval: d, repeats: false) { _ in f() }, forMode: .common) }
        }
        v.rightMouseDown(with: NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: 40, y: 35), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        NotificationCenter.default.removeObserver(o)
        // Dọn dẹp cần thêm vài vòng lặp chính khi máy đang bận; quá một giây thì coi là rò bộ nhớ.
        let end = CACurrentMediaTime() + 1; var spins = 0
        while old != nil, CACurrentMediaTime() < end { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }; spins += 1 }
        print("DON", old == nil, spins, String(format: "%.2f s", CACurrentMediaTime() - end + 1)); fflush(stdout)
        check("dựng lại dock lúc menu đang mở", opened && docks.first != nil && old == nil)      // dock cũ phải được giải phóng thật, nếu không bài này vô nghĩa
    }
    /// Dock phải ẩn và hiện đúng ở từng chế độ, kể cả khi Cài đặt đang mở.
    private func hideTest(_ c: DockController, _ check: @escaping (String, Bool) -> Void) {
        let s = Store.shared, f = c.screen.frame, far = NSPoint(x: f.midX, y: f.midY + 100), edge = NSPoint(x: f.midX, y: c.panel.frame.minY + 1)
        let t = NSWindow(contentRect: NSRect(x: f.midX - 200, y: f.midY, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false); t.isReleasedWhenClosed = false; t.title = "Thử"
        c.ownOnly = true; var hold = false
        func low(_ y: Double) { t.setFrameOrigin(NSPoint(x: f.midX - 200, y: y)); t.orderFrontRegardless() }
        let steps: [(String, () -> Void, () -> Bool)] = [
            ("Tự ẩn: không có gì thì ẩn", { s.config.hideMode = .auto; c.pointer(far) }, { c.hiddenNow }),
            ("Đang ẩn: thông báo làm riêng biểu tượng nhảy lên", { c.ring(Store.finder) }, { c.hiddenNow && c.pops.count == 1 && c.pops[0].isVisible && c.pops[0].frame.minY == f.minY }),
            ("Đang ẩn: mở app lên thì thôi nhảy", { c.calm(Store.finder) }, { c.hiddenNow && c.pops.isEmpty }),
            ("Đang nhảy mà gọi dock lên thì nhảy tiếp trên dock", { c.ring(Store.finder); c.pointer(edge) }, { !c.hiddenNow && c.pops.isEmpty && c.state.bounce["a:" + Store.finder] != nil }),
            ("Nhảy xong biểu tượng về chỗ cũ", { c.calm(Store.finder) }, { c.state.bounce.isEmpty }),
            ("Tự ẩn: chạm mép dưới thì hiện", { c.pointer(edge) }, { !c.hiddenNow }),
            ("Tự ẩn: rời chuột thì ẩn", { c.pointer(far) }, { c.hiddenNow }),
            ("Tự ẩn: mở Cài đặt mục Dock vẫn ẩn", { self.pretendActive = true; self.openSettings(.dock) }, { c.hiddenNow }),
            ("Chọn giao diện thì dock hiện", { self.nav.tab = .look }, { !c.hiddenNow }),
            ("Chuyển mục khác thì ẩn lại", { self.nav.tab = .general }, { c.hiddenNow }),
            ("Sắp xếp tiện ích thì dock hiện", { self.nav.tab = .widgets }, { !c.hiddenNow }),
            ("Chuyển sang app khác thì ẩn", { self.pretendActive = false; c.sync() }, { c.hiddenNow }),
            ("Đóng Cài đặt vẫn ẩn", { self.settings?.close() }, { c.hiddenNow && self.settings == nil }),
            ("Mở bảng thì dock hiện", { Popup.shared.show(.workspaces, c, c.slot(id: "ws")!, key: false) }, { !c.hiddenNow }),
            ("Đóng bảng thì ẩn", { Popup.shared.close(); c.pointer(far) }, { c.hiddenNow }),
            ("Luôn hiện: dock hiện", { s.config.hideMode = .always }, { !c.hiddenNow }),
            ("Luôn hiện: app toàn màn hình thì ẩn", { c.fakeFull = .space; c.checkCover() }, { c.hiddenNow }),
            ("Toàn màn hình: thú chơi hay Dock cũ lên vẫn ẩn", { c.overview = true; if let a = Pets.shared.actors.first { Pets.shared.stroke(a.id) }; c.sync() }, { c.hiddenNow }),
            ("Toàn màn hình: giữ chuột ở mép dưới thì hiện", { c.overview = false; c.pointer(edge) }, { !c.hiddenNow }),
            ("", {}, { true }),
            ("Toàn màn hình: chuột nằm yên thì ẩn lại", {}, { c.checkPointer(); return true }),
            ("Toàn màn hình: đã ẩn lại", { c.checkPointer(); c.pointer(edge) }, { c.hiddenNow }),
            ("Phủ kín: chạm mép dưới vẫn ẩn", { c.pointer(far); c.fakeFull = .cover; c.checkCover(); c.pointer(edge); c.ring(Store.finder) }, { c.hiddenNow && c.pops.isEmpty }),
            ("Thoát toàn màn hình thì hiện lại", { c.pointer(far); c.fakeFull = Full.no; c.checkCover() }, { !c.hiddenNow }),
            ("Về lại tự ẩn", { c.fakeFull = nil; Pets.shared.rest(); s.config.hideMode = .auto; c.sync() }, { true }),
            ("", {}, { true }),
            ("Mission Control thì hiện", { c.overview = true }, { !c.hiddenNow }),
            ("Thoát Mission Control thì ẩn", { c.overview = false }, { c.hiddenNow }),
            ("Kéo tệp vào rồi huỷ thì ẩn", { _ = c.dropHover(CGPoint(x: f.width / 2, y: 30), []); _ = c.dropHover(nil, []); c.pointer(far) }, { c.hiddenNow }),
            ("Đang ẩn: vuốt ve thú thì dock hiện", { if let a = Pets.shared.actors.first { Pets.shared.stroke(a.id); c.sync() } }, { !c.hiddenNow }),
            ("Vuốt ve chưa xong thì chưa ẩn", {}, { c.state.reveal > 0.5 }),
            ("", {}, { true }),
            ("Vuốt ve xong thì ẩn", {}, { c.hiddenNow }),
            ("Đang ẩn: chơi thì dock hiện", { if let a = Pets.shared.actors.first { Pets.shared.play(a.id, .bubbles); c.sync() } }, { !c.hiddenNow && Pets.shared.busy }),
            ("Đang chơi mà bấm sang cửa sổ khác thì ẩn ngay", { c.clickedAway(far) }, { c.hiddenNow && Pets.shared.game == nil && Pets.shared.actors.allSatisfy { $0.y == 0 } }),
            ("Đang ăn mà bấm sang cửa sổ khác thì ẩn ngay", { if let a = Pets.shared.actors.first { Pets.shared.feed(a.id); c.sync() }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { hold = Pets.shared.busy && c.state.reveal > 0.5; c.clickedAway(far) } }, { hold && c.hiddenNow }),
            ("Trốn tìm: bấm trượt sát dock thì vẫn chơi", { if let a = Pets.shared.actors.first { Pets.shared.play(a.id, .hide); c.sync() }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { c.clickedAway(NSPoint(x: c.dockRect.midX, y: c.dockRect.maxY + 30)) } }, { !c.hiddenNow && Pets.shared.busy }),
            ("Trốn tìm: bấm sang cửa sổ khác thì ẩn", { c.clickedAway(far) }, { c.hiddenNow && Pets.shared.game == nil }),
            ("Né: cửa sổ xa thì hiện", { s.config.hideMode = .dodge; low(f.midY) }, { !c.hiddenNow }),
            ("Né: cửa sổ đè thì ẩn", { low(f.minY + 20) }, { c.hiddenNow }),
            ("Né: vẫn gọi lên được từ mép dưới", { c.pointer(edge) }, { !c.hiddenNow }),
            ("Né: rời chuột thì ẩn lại", { c.pointer(far) }, { c.hiddenNow }),
            ("Né: dời cửa sổ đi thì hiện", { low(f.midY) }, { !c.hiddenNow }),
            ("Né: cửa sổ Cài đặt của app cũng né", { t.orderOut(nil); self.openSettings(.dock); self.settings?.setFrameOrigin(NSPoint(x: f.midX - 380, y: f.minY + 10)) }, { c.hiddenNow }),
            ("Luôn hiện: có cửa sổ đè vẫn hiện", { s.config.hideMode = .always }, { !c.hiddenNow }),
            ("Hình thú được vẽ lại liên tục", { PetLayer.draws = 0 }, { print("  vẽ \(PetLayer.draws) lần trong 1,3 giây"); return PetLayer.draws > 50 }),
            ("Hình thú được vẽ lại ở giao diện không có cảnh động", { s.config.theme = .kinh; PetLayer.draws = 0 }, { print("  vẽ \(PetLayer.draws) lần"); return PetLayer.draws > 50 }),
        ]
        func run(_ i: Int) {
            if c.panel.frame.minY != f.minY { print("MEP", c.panel.frame.minY, c.screen.visibleFrame.minY) }
            guard i < steps.count else { t.close(); self.settings?.close(); self.buildDocks(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.menuTest(check); print("HET"); fflush(stdout) }; return }
            steps[i].1(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { if !steps[i].0.isEmpty { let ok = steps[i].2(); check(steps[i].0, ok); if !ok { print("  VI SAO", c.why, "chào:", self.welcome?.isVisible as Any) } }; run(i + 1) }
        }
        run(0)
    }
    /// Chạy dồn: đổi hết theme, cỡ, mục cài đặt, không gian; in bộ nhớ trước và sau.
    private func soak() {
        guard let c = docks.first else { return }
        func mb() -> Int { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Int(i.phys_footprint / 1_048_576) }
        let s = Store.shared, all = Theme.list.map(\.id), t0 = mb(); var i = 0, top = 0
        let keep = s.config.theme; func round(_ r: Int) {
            guard r < 3 else { settings?.close(); s.config.theme = keep; s.config.iconSize = 46; DispatchQueue.main.asyncAfter(deadline: .now() + 4) { print("bộ nhớ đầu \(t0) MB, cao nhất \(top) MB, cuối \(mb()) MB, theme đã qua \(i)"); fflush(stdout) }; return }
            if r == 1 { openSettings(.look) }
            for (j, id) in all.enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + Double(j) * 0.4) { s.config.theme = id; s.config.iconSize = 34 + Double(j % 6) * 4; if r == 1 { self.nav.tab = Tab.allCases[j % Tab.allCases.count] }; if r == 2 { s.nextWorkspace(); if let w = c.slot(id: "ws") { Popup.shared.toggle(.workspaces, c, w) } }; i += 1; top = max(top, mb()) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(all.count) * 0.4 + 0.5) { Popup.shared.close(); print("vòng \(r + 1): \(mb()) MB"); fflush(stdout); round(r + 1) }
        }
        round(0)
    }
    private func petTest(_ c: DockController, _ v: NSView, _ ev: (NSEvent.EventType, CGPoint) -> NSEvent, _ check: (String, Bool) -> Void) {
        let p = Pets.shared, st = c.state, m = CGPoint(x: 0, y: -999); func run(_ n: Int) { for _ in 0..<n { p.step(1 / 60, st, mouse: m, inside: false) } }
        guard let a = p.actors.first else { check("có thú trên dock", false); return }
        check("có thú trên dock", p.list.count == 1); run(5); func mid() -> CGPoint { CGPoint(x: a.x, y: a.ground + a.y + 18 * p.scale(a, st.k)) }
        let bond = p.list[0].bond; var q = mid(); v.mouseDown(with: ev(.leftMouseDown, q)); v.mouseUp(with: ev(.leftMouseUp, q)); check("bấm để vuốt ve", p.list[0].bond > bond && a.act == .happy); run(150)
        q = mid(); v.mouseDown(with: ev(.leftMouseDown, q)); v.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: q.x + 120, y: q.y + 90))); check("nhấc lên", a.act == .held && a.y > 40)
        v.mouseUp(with: ev(.leftMouseUp, .zero)); run(200); check("thả rơi xuống mép dock", a.y == 0 && a.act != .fall && abs(a.ground - p.ground(st)) < 0.1 && a.x >= p.lo && a.x <= p.hi)
        let f0 = p.list[0].food; p.feed(a.id); check("cho ăn", p.list[0].food > f0 && a.act == .eat); run(400); check("ăn xong đi chỗ khác", a.act != .eat)
check("cho ăn thì dock chờ, ăn xong thì thôi", !p.busy)
        /// Chạy tới khi xong, theo dõi từng khung: không giật chỗ, không lơ lửng, không ra khỏi dock.
        func watch(_ n: Int, _ m: CGPoint = CGPoint(x: 0, y: -999), until done: () -> Bool = { false }) -> (ok: Bool, frames: Int) {
            var ok = true; for f in 0..<n { let old = p.actors.map { ($0.x, $0.y, $0.sink) }; p.step(1 / 60, st, mouse: m, inside: false)
                for (b, o) in zip(p.actors, old) { let z = p.scale(b); if abs(b.x - o.0) > 4.5 * z && o.2 < 0.9 || abs(b.y - o.1) > 6 || b.ground != p.ground(st) || b.x < p.lo - 0.5 || b.x > p.hi + 0.5 || b.y > 60 { if ok { print("LECH", b.kind, b.act, p.game?.kind as Any, b.x - o.0, b.y - o.1, b.ground - p.ground(st), b.y) }; ok = false } }
                if done() { return (ok, f) } }; return (ok, n) }
        for q in PlayKind.menu { p.play(a.id, q); let on = p.busy && a.act == .play; let w = watch(2400) { p.game == nil }; let after = watch(400); check("chơi \(q.title), xong sau \(w.frames / 60) giây", on && w.ok && after.ok && w.frames < 2000 && !p.busy) }
        p.play(a.id, .ball); p.nap(a.id); check("đang chơi mà cho ngủ thì thôi chơi", p.game == nil && a.act == .sleep && !p.busy); p.nap(a.id)
        p.play(a.id, .hide); var tim = false; for _ in 0..<1200 where p.game != nil { run(1); if p.game?.stage == 2, a.sink < 0.5 { p.stroke(a.id); tim = p.game == nil; break } }; check("trốn tìm: bấm lúc ló đầu là tìm thấy", tim && a.act == .happy); run(300)
        p.set(a, .sleep, 99); run(60); let bx = a.x, lo = p.lo; c.pointer(c.screenPoint(CGPoint(x: a.x, y: 35))); st.bounce["a:" + Store.finder] = 40; run(60); check("dock phồng, biểu tượng nhảy: thú vẫn đứng yên", a.x == bx && a.y == 0 && p.lo == lo && a.ground == p.ground(st)); st.bounce = [:]; c.pointer(NSPoint(x: 5, y: 900)); p.set(a, .idle, 1)
        a.y = 40; p.rest(); check("dock ẩn thì thú về mặt đất", a.y == 0)
        p.nap(a.id); run(120); check("ngủ thì nhắm mắt", a.act == .sleep && a.pose.eye < 0.1)
        for k in PetKind.allCases.prefix(4) { p.adopt(k) }; check("tối đa ba con", p.list.count == 3 && p.actors.count == 3)
        run(2); let di = watch(60 * 240); check("bốn phút đi lại: không giật, không lơ lửng, không ra khỏi dock", di.ok)
        var dong = 0; for _ in 0..<60 * 120 { run(1); let q = p.actors.filter { [.sit, .lie, .idle, .sleep].contains($0.act) }; for i in q.indices { for j in q.indices where j > i && abs(q[i].x - q[j].x) < 24 { dong += 1 } } }; check("hiếm khi đứng chồng lên nhau (\(dong * 100 / 7200)% thời gian)", dong < 1100)
        for q in PlayKind.menu { p.play(p.list[0].id, q); let w = watch(2400) { p.game == nil }; _ = watch(200); check("cả đàn chơi \(q.title)", w.ok && w.frames < 2000) }
        let id = p.list[2].id; p.release(id); check("trả về nhà", p.list.count == 2 && p.actor(id) == nil)
        var d = p.list[0]; for _ in 0..<500 { d.pass(3600, asleep: false) }; check("bỏ bê lâu vẫn sống", d.food >= 5 && d.joy >= 5 && d.rest >= 5)
        p.hidden = true; check("ẩn thú", p.hit(CGPoint(x: a.x, y: a.ground + 12), st.k) == nil && c.petMenu(a).items.contains { $0.title == "Ẩn thú" } && p.mood[p.list[0].id] == "Đang ẩn")
        p.hidden = false; run(5); check("hiện lại", p.actors.allSatisfy { $0.placed && p.hit(CGPoint(x: $0.x, y: $0.ground + 12), st.k) != nil })
        Store.shared.saveNow(); let e = (try? Data(contentsOf: Store.dir.appendingPathComponent("config.json"))).flatMap { try? JSONDecoder().decode(Config.self, from: $0) }; check("lưu thú", e?.pets.map(\.name) == p.list.map(\.name))
    }
    /// Quay thử đúng vùng dock trong ba giây, không thu tiếng.
    private func recTest() {
        guard let c = docks.first else { return }
        let e = ProcessInfo.processInfo.environment["BEN_RECTEST"]!; Store.shared.config.recSystemAudio = e.contains("may"); Store.shared.config.recMic = e.contains("mic"); let f = c.screen.frame, d = c.dockRect
        Capture.shared.recordRegion(c.screen, CGRect(x: d.minX - f.minX, y: f.maxY - d.maxY, width: d.width, height: d.height).integral)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { print("quay:", Capture.shared.on, Capture.shared.error); fflush(stdout); Capture.shared.stop { print("xong:", Media.recent(Media.shots, 3).map(\.lastPathComponent), Capture.shared.error); fflush(stdout) } }
    }
    /// Ghi âm thử ba giây: "mic", "may" hoặc "mic+may"; "mic=<tên>" để chọn thiết bị.
    private func soundTest(_ t: String) {
        let s = Store.shared, v = Voice.shared, io = AudioIO.shared
        print("vào:", io.inputs.map(\.name), "ra:", io.outputs.map(\.name))
        s.config.voiceMic = t.contains("mic"); s.config.voiceSystem = t.contains("may")
        if let n = t.split(separator: "=").dropFirst().first { s.config.micID = io.inputs.first { $0.name.contains(n) }?.id ?? "" }
        v.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            print("đang ghi:", v.on, "mức cao nhất: \(Int((v.levels.max() ?? 0) * 100))%", "im:", v.quiet, v.error)
            v.stop { print("tệp:", v.files.map(\.lastPathComponent), v.error); print("HET"); fflush(stdout) }
        }
    }
    private func debugOpen(_ t: String) {
        guard let c = docks.first else { return }
        if t == "settings" { openSettings(ProcessInfo.processInfo.environment["BEN_TAB"].flatMap(Tab.init)) } else if let s = c.slot(id: t) { c.click(s, CGPoint(x: s.x + 5, y: 30)) }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems(); let s = Store.shared
        if Capture.shared.on { m.act("Dừng quay màn hình", "stop.circle") { Capture.shared.stop() } }
        if Voice.shared.on { m.act("Dừng ghi âm", "stop.circle") { Voice.shared.stop() } }
        if m.items.count > 0 { m.addItem(.separator()) }
        for w in s.config.workspaces { m.act(w.name, w.symbol) { s.config.current = w.id }.state = w.id == s.config.current ? .on : .off }
        m.addItem(.separator())
        if !Pets.shared.list.isEmpty { m.act(Pets.shared.hidden ? "Hiện thú" : "Ẩn thú", Pets.shared.hidden ? "eye" : "eye.slash") { Pets.shared.hidden.toggle() }; m.addItem(.separator()) }
        if Updater.shared.step == .found || Updater.shared.step == .ready { m.act("Có bản \(Updater.shared.release?.version ?? "")…", "arrow.down.circle") { AskWindow.shared.show(front: true) } }
        m.act("Cài đặt…", "gearshape") { self.openSettings() }.keyEquivalent = ","
        m.act("Thoát Dock Studio", "power") { NSApp.terminate(nil) }.keyEquivalent = "q"
    }
}

enum AppIcon {
    @MainActor static func view() -> some View {
        func tile(_ a: UInt32, _ b: UInt32, _ z: Double) -> some View {
            RoundedRectangle(cornerRadius: z * 0.25, style: .continuous).fill(LinearGradient(colors: [Color(hex: a), Color(hex: b)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: z * 0.25, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 4))
                .frame(width: z, height: z).shadow(color: Color(hex: 0x0B1440, 0.35), radius: 16, y: 12)
        }
        // Thanh dock với ô giữa phóng to, trên ô là ba thanh trượt: dock tuỳ biến được.
        return ZStack {
            LinearGradient(colors: [Color(hex: 0x6FB4FF), Color(hex: 0x3D6BF2), Color(hex: 0x3A35B8)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.white.opacity(0.38), .clear], center: UnitPoint(x: 0.5, y: 0.1), startRadius: 0, endRadius: 520)
            RoundedRectangle(cornerRadius: 74, style: .continuous).fill(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.24)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 74, style: .continuous).strokeBorder(.white.opacity(0.65), lineWidth: 5))
                .frame(width: 688, height: 218).shadow(color: Color(hex: 0x0B1440, 0.3), radius: 30, y: 22).offset(y: 78)
            HStack(alignment: .bottom, spacing: 34) {
                tile(0xFFC35A, 0xFF8A2B, 146)
                tile(0xFFFFFF, 0xE3EAFB, 288).overlay {
                    VStack(spacing: 30) { ForEach(0..<3) { i in
                        let c = [Color(hex: 0xFF5D73), Color(hex: 0x3D6BF2), Color(hex: 0x1FB88A)][i], at = [30.0, -38, 14][i]
                        ZStack { Capsule().fill(Color(hex: 0xBCC8E4)).frame(width: 184, height: 18); Circle().fill(c).frame(width: 50, height: 50).overlay(Circle().strokeBorder(.white, lineWidth: 7)).offset(x: at) }.frame(height: 40)
                    } }
                }
                tile(0x5BE3B4, 0x17A982, 146)
            }.frame(height: 288, alignment: .bottom).offset(y: 7)
        }.frame(width: 824, height: 824).clipShape(RoundedRectangle(cornerRadius: 186, style: .continuous)).frame(width: 1024, height: 1024)
    }
    static func write(_ path: String) {
        MainActor.assumeIsolated {
            let r = Snap(view(), 1)
            if let c = r.cgImage { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
        }
    }
}
