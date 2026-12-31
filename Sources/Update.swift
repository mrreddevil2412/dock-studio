import AppKit
import Security
import ServiceManagement
import SwiftUI

/// Tìm bản mới trên GitHub, tải về, đối chiếu chữ ký rồi thay app.
/// Chỉ nhận bản ký bằng đúng khoá của bản đang chạy, nên tệp bị tráo trên đường tải hay trên GitHub đều bị từ chối.
@Observable final class Updater {
    static let shared = Updater()
    struct Release { var version: String; var zip: URL; var page: URL }
    enum Step: Equatable { case idle, checking, latest, found, loading, ready, failed(String) }
    private(set) var step = Step.idle
    private(set) var release: Release?
    private(set) var notes: [NoteLine] = []
    @ObservationIgnored private var fresh: URL?
    @ObservationIgnored private var checked = Date.distantPast

    private static let env = ProcessInfo.processInfo.environment
    /// Gọi kho theo mã số để đổi tên tài khoản hay tên kho vẫn tìm thấy.
    private static let feed = URL(string: env["BEN_FEED"] ?? "https://api.github.com/repositories/1517694046/releases/latest")!
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    static func newer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    /// Điều kiện chữ ký của bản đang chạy. Ký tạm (ad hoc) thì điều kiện gắn với đúng một bản dựng, không dùng để nhận bản mới được.
    private static let rule: SecRequirement? = {
        var me: SecCode?, code: SecStaticCode?, r: SecRequirement?, t: CFString?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &r) == errSecSuccess, let r, SecRequirementCopyString(r, [], &t) == errSecSuccess,
              let s = t as String?, s.contains("certificate"), !s.contains("cdhash") else { return nil }
        return r
    }()
    /// Bản dựng riêng ký khác bản công khai thì chỉ báo có bản mới, không tự thay.
    let canInstall = Bundle.main.bundleIdentifier == "app.dockstudio.mac" && rule != nil && FileManager.default.isWritableFile(atPath: Bundle.main.bundlePath) && !Bundle.main.bundlePath.contains("/AppTranslocation/")

    // MARK: Tìm và tải

    /// Gọi mỗi phút: sáu giờ hỏi GitHub một lần, có bản mới thì tải sẵn. Rồi hỏi người dùng, hoặc đợi máy rảnh mà cài nếu họ đã chọn tự cập nhật.
    func tick() {
        guard Store.shared.config.autoUpdate, AskWindow.shared.window == nil, step != .loading, step != .checking else { return }
        Task { @MainActor in
            if Date().timeIntervalSince(checked) > 6 * 3600, step != .ready { await check() }
            await follow()
        }
    }
    @MainActor private func follow() async {
        guard step == .found || step == .ready, let r = release else { return }
        let ask = Store.shared.config.askUpdate
        guard !ask || AskWindow.due(r.version, Store.shared.config) else { return }
        if step == .found, canInstall { await load(); guard step == .ready else { return } }
        if !ask { if step == .ready, quiet { install() } }
        else if AskWindow.shared.window == nil, !occupied { AskWindow.shared.show(front: false) }
    }
    /// Người dùng tự bấm kiểm tra: có bản mới thì tải rồi hỏi ngay, kể cả khi trước đó đã bấm Để sau.
    @MainActor func look() async {
        await check(); if step == .found { if canInstall { await load() }; if step == .ready || step == .found { AskWindow.shared.show(front: true) } }
    }
    /// Người dùng bấm Cập nhật ngay.
    @MainActor func now() async {
        if case .failed = step, release != nil { step = .found }
        await load(); install()
    }
    /// Người dùng bấm Để sau: bỏ gói đã tải, để lần sau còn tìm được bản mới hơn nữa.
    func shelve() {
        guard step == .ready else { return }
        if let fresh { try? FileManager.default.removeItem(at: fresh.deletingLastPathComponent()) }; fresh = nil; step = .found
    }
    /// Đang quay, ghi âm, xem toàn màn hình, hay mở bảng của app thì chưa hỏi, chưa cài.
    private var occupied: Bool { Capture.shared.on || Voice.shared.on || Popup.shared.isOpen || AppDelegate.shared.docks.contains { $0.full != .no } }
    /// Không cài lúc đang quay, ghi âm, hẹn giờ, mở cửa sổ của app, hay vừa chạm chuột và bàn phím.
    private var quiet: Bool {
        !occupied && !Focus.shared.active && !NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
            && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > (Double(Self.env["BEN_IDLE"] ?? "") ?? 120)
    }

    @MainActor func check() async {
        guard step != .checking, step != .loading, step != .ready else { return }
        step = .checking; checked = Date()
        var q = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20); q.setValue("DockStudio", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: q), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = o["tag_name"] as? String,
              let page = (o["html_url"] as? String).flatMap(URL.init), let zip = (o["assets"] as? [[String: Any]] ?? []).compactMap({ ($0["browser_download_url"] as? String).flatMap(URL.init) }).first(where: { $0.pathExtension == "zip" })
        else { step = .failed("Chưa hỏi được GitHub. Dock Studio sẽ thử lại sau."); return }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard Self.newer(v, than: Self.current) else { step = .latest; return }
        notes = NoteLine.read(await Self.history(q) ?? [(v, o["body"] as? String ?? "")])
        release = Release(version: v, zip: zip, page: page); step = .found
    }

    /// Ghi chú của mọi bản mới hơn bản đang dùng, để ai bỏ qua vài bản vẫn đọc đủ.
    private static func history(_ latest: URLRequest) async -> [(version: String, body: String)]? {
        var q = latest; q.url = URL(string: env["BEN_FEEDS"] ?? feed.absoluteString.replacingOccurrences(of: "/latest", with: "?per_page=20"))
        guard let (d, _) = try? await URLSession.shared.data(for: q), let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        let r = l.compactMap { x -> (version: String, body: String)? in
            guard x["draft"] as? Bool != true, x["prerelease"] as? Bool != true, let t = x["tag_name"] as? String, let b = x["body"] as? String else { return nil }
            let v = t.hasPrefix("v") ? String(t.dropFirst()) : t; return newer(v, than: current) ? (v, b) : nil
        }.sorted { newer($0.version, than: $1.version) }
        return r.isEmpty ? nil : r
    }

    @MainActor func load() async {
        guard canInstall, step == .found, let r = release else { return }
        step = .loading
        let here = Bundle.main.bundleURL
        do {
            let (tmp, _) = try await URLSession.shared.download(from: r.zip)
            // Cùng ổ đĩa với app để lúc thay chỉ là đổi tên.
            let box = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: here, create: true)
            let app = try await Task.detached { try Self.open(tmp, in: box, version: r.version) }.value
            fresh = app; step = .ready
        } catch { step = .failed((error as? Refused)?.why ?? "Tải bản \(r.version) chưa xong. Dock Studio sẽ thử lại sau.") }
    }
    private struct Refused: Error { var why: String }
    private static func open(_ zip: URL, in box: URL, version: String) throws -> URL {
        defer { try? FileManager.default.removeItem(at: zip) }
        do {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", zip.path, box.path]
            try p.run(); p.waitUntilExit()
            let app = box.appendingPathComponent("Dock Studio.app")
            guard p.terminationStatus == 0, let b = Bundle(url: app) else { throw Refused(why: "Tệp tải về bị hỏng. Dock Studio sẽ thử lại sau.") }
            var code: SecStaticCode?
            guard let rule, SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess
            else { throw Refused(why: "Bản tải về không đúng chữ ký của Dock Studio nên đã bị bỏ.") }
            // Số bản nằm trong phần đã ký, nên không thể đưa bản cũ ra giả làm bản mới.
            guard b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version, newer(version, than: current) else { throw Refused(why: "Số bản trong tệp tải về không khớp nên đã bị bỏ.") }
            return app
        } catch { try? FileManager.default.removeItem(at: box); throw error }
    }

    // MARK: Cài

    func install() {
        guard step == .ready, let fresh else { return }
        do {
            _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: fresh)
            try? FileManager.default.removeItem(at: fresh.deletingLastPathComponent())
            AppDelegate.shared.relaunch()
        } catch { step = .failed("macOS không cho thay app. Bạn tải bản mới từ trang GitHub rồi chép đè giúp.") }
    }
}

struct UpdateSection: Seen {
    @Bindable var s = Store.shared
    var u = Updater.shared
    var seen: some View {
        Section("Cập nhật") {
            Picker(selection: $s.config.updates) { ForEach(UpdateMode.allCases, id: \.self) { Text($0.title).tag($0) } } label: { Text("Khi có bản mới"); Text(u.canInstall || s.config.updates == .off ? s.config.updates.detail : "Bản đang dùng không tự cài được, bạn tải về rồi chép đè.") }
            LabeledContent {
                switch u.step {
                case .checking, .loading: ProgressView().controlSize(.small)
                case .found: Button("Xem bản mới") { AskWindow.shared.show(front: true) }
                case .ready: Button("Xem và cài") { AskWindow.shared.show(front: true) }
                default: Button("Kiểm tra ngay") { Task { await u.look() } }
                }
            } label: { Text("Phiên bản \(Updater.current)"); if let t = note { Text(t) } }
        }
    }
    private var note: String? {
        switch u.step {
        case .idle: nil
        case .checking: "Đang hỏi GitHub"
        case .latest: "Bạn đang dùng bản mới nhất"
        case .found: "Đã có bản \(u.release?.version ?? "")"
        case .loading: "Đang tải bản \(u.release?.version ?? "")"
        case .ready: "Bản \(u.release?.version ?? "") đã tải xong"
        case .failed(let t): t
        }
    }
}

/// Mở cùng máy. macOS có thể bắt duyệt trong System Settings, lúc đó chỉ đường cho người dùng.
struct LoginToggle: Seen {
    @State private var st = SystemDock.loginStatus
    @State private var failed = false
    var seen: some View {
        Toggle(isOn: Binding(get: { st != .off }, set: { failed = !SystemDock.setLogin($0); st = SystemDock.loginStatus })) {
            Text("Mở Dock Studio cùng máy"); Text("Dock Studio tự mở mỗi khi bạn đăng nhập vào máy.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in st = SystemDock.loginStatus }
        if st == .waiting || failed {
            HStack { Text(failed ? "macOS chưa nhận. Bạn thêm Dock Studio trong mục Login Items giúp." : "macOS đang chờ bạn cho phép trong mục Login Items.").font(.callout).foregroundStyle(.secondary); Spacer(); Button("Mở Login Items") { SystemDock.openLoginItems() } }
        }
    }
}
