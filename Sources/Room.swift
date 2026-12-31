import AppKit

/// Cửa sổ dừng ở đâu khi dock luôn hiện.
enum RoomMode: String, Codable, CaseIterable {
    case full, behind, snug, none
    var title: String { switch self { case .full: "Trên cả cảnh và thú"; case .behind: "Giữa cảnh và thú"; case .snug: "Sát thanh dock"; case .none: "Không chừa" } }
}

/// macOS chỉ chừa chỗ cho Dock của chính nó, nên cửa sổ phóng to sẽ chạy xuống dưới Dock Studio.
/// Ở chế độ Luôn hiện, cửa sổ nào chạm đáy màn hình thì được co chiều cao lại cho vừa phía trên dock. Cần quyền Trợ năng.
/// Chỉ đụng tới cửa sổ chạm đáy (phóng to, xếp nửa màn hình, xếp góc); cửa sổ người dùng tự kéo xuống thấp thì để yên.
final class Room {
    static let shared = Room()
    private struct Fit { var bottom: Double, original: Double }
    private var fits: [CGWindowID: Fit] = [:]           // cửa sổ đã co, để trả lại khi đổi chế độ
    private var seen: [CGWindowID: CGRect] = [:]
    private var tries: [CGWindowID: Int] = [:]
    private var working = false, turn = 0
    private let queue = DispatchQueue(label: "ben.room")
    private let only = ProcessInfo.processInfo.environment["BEN_ROOM_PID"].flatMap { pid_t($0) }        // lúc thử chỉ đụng cửa sổ thử

    /// Cảnh nhô lên trên mép dock bao nhiêu điểm, đo từ hình xuất ở cỡ 46.
    static let skyline: [ThemeID: Double] = [.ben: 40, .beca: 28, .caphe: 53, .caurong: 59, .cyberpunk: 62, .dalat: 60, .daytoc: 15, .deche: 57, .dienbien: 61, .donglua: 42, .giangsinh: 62, .hanoi: 63, .hue: 62, .khonggian: 64, .khunglong: 66, .phoco: 42, .saigon: 64, .saigonmua: 59, .sapa: 42, .suongmai: 7, .tau: 50, .tet: 47, .thanchi: 6, .thaonguyen: 60, .laclong: 56, .trongdong: 60, .giong: 62, .aulac: 58, .haibatrung: 62, .bachdang: 58, .thanglong: 62, .champa: 62, .quangtrung: 62, .trieunguyen: 60]
    /// Khoảng từ mép trên dock tới đáy cửa sổ.
    static func gap(_ mode: RoomMode, _ theme: Theme, _ k: Double, pets: Double) -> Double {
        // Nằm giữa: đáy cửa sổ khuất sau hàng cây, cảnh vẽ đè lên cửa sổ, thú đi phía trước. Ở cỡ biểu tượng 32 là 12 điểm trên mép dock.
        if mode == .behind { return max(8, min(17.25, skyline[theme.id] ?? 0) * k) }
        guard mode == .full else { return 8 }
        return max((skyline[theme.id] ?? (theme.scene ? 60 : 0)) * k, pets) + 8
    }
    private var on: Bool { let c = Store.shared.config; return c.hideMode == .always && c.room != .none }

    func tick(_ docks: [DockController]) {
        guard on || !fits.isEmpty, !working, NSEvent.pressedMouseButtons == 0 || only != nil, !docks.contains(where: { $0.overview || $0.full != .no }), AXIsProcessTrusted(), let main = NSScreen.screens.first else { return }
        let flip = main.frame.maxY, s = Store.shared, pets = Pets.shared
        let tall = pets.hidden || pets.actors.isEmpty ? 0 : pets.actors.map { 48 * pets.scale($0) + Pets.lift(s.theme) * pets.size }.max()!
        // Toạ độ cửa sổ tính từ trên xuống. Đáy là chân dock: mép màn hình, hoặc mép trên Dock macOS nếu Dock đó còn hiện.
        let areas = docks.map { d -> (screen: CGRect, floor: Double, limit: Double) in let f = d.screen.frame
            return (CGRect(x: f.minX, y: flip - f.maxY, width: f.width, height: f.height), flip - d.panel.frame.minY, flip - d.dockRect.maxY - Self.gap(s.config.room, s.theme, d.state.k, pets: d.state.primary ? tall : 0)) }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var now: [CGWindowID: CGRect] = [:], jobs: [(id: CGWindowID, pid: pid_t, from: CGRect, bottom: Double)] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != getpid(), only == nil || only == pid,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b), f.width > 200, f.height > 200,
                  let a = areas.first(where: { $0.screen.contains(CGPoint(x: f.midX, y: f.midY)) }) else { continue }
            now[id] = f
            guard let bottom = Self.target(f, floor: a.floor, limit: a.limit, on: on, fitted: fits[id].map { ($0.bottom, $0.original) }) else { tries[id] = nil; if let q = fits[id], abs(q.bottom - f.maxY) > 3 { fits[id] = nil }; continue }
            // Đang kéo hay đang chạy hiệu ứng phóng to thì đợi cửa sổ đứng yên. Thử hai lần không được thì thôi.
            if seen[id] == f, tries[id, default: 0] < 2 { jobs.append((id, pid, f, bottom)) }
        }
        // Đã đổi chế độ mà cửa sổ không chịu trả lại thì thôi; cửa sổ đã đóng thì quên đi.
        seen = now; if !on { fits = fits.filter { tries[$0.key, default: 0] < 2 } }
        turn += 1; if turn % 40 == 0, !fits.isEmpty { let all = Set((CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowNumber as String] as? CGWindowID }); fits = fits.filter { all.contains($0.key) } }
        guard !jobs.isEmpty else { return }
        for j in jobs { tries[j.id, default: 0] += 1 }
        working = true
        queue.async {
            let done = jobs.filter { Self.resize($0.pid, $0.from, $0.bottom) }
            DispatchQueue.main.async { self.working = false
                for j in done { if self.on { self.fits[j.id] = Fit(bottom: j.bottom, original: self.fits[j.id]?.original ?? j.from.maxY) } else { self.fits[j.id] = nil }; self.tries[j.id] = nil } }
        }
    }

    /// Đáy mới của cửa sổ, hoặc nil nếu không cần đụng tới.
    static func target(_ f: CGRect, floor: Double, limit: Double, on: Bool, fitted: (bottom: Double, original: Double)?) -> Double? {
        if let q = fitted, abs(f.maxY - q.bottom) <= 3 { let want = on ? limit : q.original; return abs(want - f.maxY) > 3 && want - f.minY >= 200 ? want : nil }      // đổi giao diện, đổi cỡ, đổi chế độ thì theo
        guard on, f.maxY > limit + 1, f.maxY >= floor - 16, f.maxY <= floor + 2, limit - f.minY >= 200 else { return nil }
        return limit
    }
    private static func resize(_ pid: pid_t, _ f: CGRect, _ bottom: Double) -> Bool {
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.4)
        for w in (Apps.ax(app, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
            guard let g = frame(w), abs(g.minX - f.minX) < 3, abs(g.minY - f.minY) < 3, abs(g.width - f.width) < 3, abs(g.height - f.height) < 3 else { continue }
            if (Apps.ax(w, "AXFullScreen") as Bool?) == true { return false }
            var z = CGSize(width: f.width, height: bottom - f.minY); guard let v = AXValueCreate(.cgSize, &z), AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v) == .success else { return false }
            return frame(w).map { abs($0.maxY - bottom) < 12 } ?? false
        }
        return false
    }
    private static func frame(_ w: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a: AXValue = Apps.ax(w, kAXPositionAttribute), let b: AXValue = Apps.ax(w, kAXSizeAttribute), AXValueGetValue(a, .cgPoint, &p), AXValueGetValue(b, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
}
