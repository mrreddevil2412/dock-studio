import AppKit

/// Màn hình đang bị app chiếm trọn hay không.
enum Full: String {
    case no, space, cover      // space: Space riêng của nút xanh; cover: cửa sổ tự phủ kín, như một số trình phát và game

    private typealias Conn = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    /// macOS không có lệnh công khai để hỏi Space hiện tại là loại gì. Không tìm thấy lệnh này thì dock tự đứng ngoài Space toàn màn hình (`joins`).
    private static let calls: (Conn, Copy)? = {
        guard let h = dlopen(nil, RTLD_NOW), let a = dlsym(h, "CGSMainConnectionID"), let b = dlsym(h, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(a, to: Conn.self), unsafeBitCast(b, to: Copy.self))
    }()
    static var joins: Bool { calls != nil }

    static func space(_ s: NSScreen) -> Bool {
        guard let (conn, copy) = calls, let l = copy(conn())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).flatMap { CGDisplayCreateUUIDFromDisplayID($0)?.takeRetainedValue() }.map { CFUUIDCreateString(nil, $0) as String }
        // Tắt "Displays have separate Spaces" thì mọi màn hình chung một mục tên Main.
        let d = l.first { $0["Display Identifier"] as? String == id } ?? l.first { $0["Display Identifier"] as? String == "Main" }
        return ((d?["Current Space"] as? [String: Any])?["type"] as? Int) == 4
    }

    /// Cửa sổ nằm trên cùng ở chỗ của dock phủ kín cả màn hình, và thanh menu đã bị ẩn. `list` xếp từ trước ra sau.
    static func covers(_ list: [[String: Any]], _ screen: CGRect, _ dock: CGRect, own: Bool) -> Bool {
        var bar = false, top: CGRect?
        for w in list {
            guard let l = w[kCGWindowLayer as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b) else { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            if l == 24, owner == "Window Server", f.maxY > screen.minY + 4, f.minY < screen.minY + 60, f.midX > screen.minX, f.midX < screen.maxX { bar = true }
            guard top == nil, (0...8).contains(l), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05, f.width > 40, f.height > 40, f.intersects(dock),
                  !["Dock", "WindowManager", "Window Server", "Notification Center"].contains(owner), ((w[kCGWindowOwnerPID as String] as? Int32) == getpid()) == own else { continue }
            top = f
        }
        guard !bar, let top else { return false }
        return top.insetBy(dx: -1, dy: -1).contains(screen)
    }
}
