import AppKit
import SwiftUI

/// Khi có bản mới thì làm gì.
enum UpdateMode: CaseIterable { case ask, auto, off
    var title: String { switch self { case .ask: "Hỏi tôi trước"; case .auto: "Tự cập nhật"; case .off: "Không kiểm tra" } }
    var detail: String { switch self {
        case .ask: "Hiện những gì có trong bản mới rồi để bạn chọn."
        case .auto: "Tải và cài lúc bạn rời máy vài phút. Dock tắt rồi mở lại trong giây lát."
        case .off: "Bạn tự bấm Kiểm tra ngay khi cần." } }
}

/// Ghi chú phát hành: một dòng tiêu đề, một gạch đầu dòng hoặc một đoạn.
struct NoteLine: Identifiable, Equatable {
    enum Kind { case version, head, item, text }
    var id: Int, kind: Kind, text: String

    /// Đọc phần Markdown đơn giản của trang phát hành. Bỏ mục Cài đặt, vì ai thấy hộp này cũng đã cài rồi.
    static func read(_ notes: [(version: String, body: String)]) -> [NoteLine] {
        var out: [NoteLine] = []
        func add(_ k: Kind, _ t: String) { out.append(NoteLine(id: out.count, kind: k, text: t)) }
        for n in notes {
            if notes.count > 1 { add(.version, "Bản \(n.version)") }
            for raw in n.body.components(separatedBy: .newlines) {
                let l = raw.trimmingCharacters(in: .whitespaces); if l.isEmpty { continue }
                if l.hasPrefix("## Cài đặt") || l.hasPrefix("SHA-256") { break }
                if l.hasPrefix("#") { add(.head, l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) }
                else if l.hasPrefix("**"), l.hasSuffix("**"), l.count > 4 { add(.head, String(l.dropFirst(2).dropLast(2))) }
                else if l.hasPrefix("- ") || l.hasPrefix("* ") { add(.item, String(l.dropFirst(2))) }
                else { add(.text, l) }
            }
        }
        return Array(out.prefix(200))
    }
    var styled: AttributedString { (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text) }
}

/// Hộp hỏi cập nhật. Hiện lên mà không giành bàn phím của app đang dùng.
final class AskWindow: NSObject, NSWindowDelegate {
    static let shared = AskWindow()
    private(set) var window: NSWindow?
    /// Người dùng bấm "Để sau" thì ba ngày nữa mới hỏi lại bản đó; có bản mới hơn thì hỏi ngay.
    static func due(_ version: String, _ c: Config, _ now: Double = Date().timeIntervalSince1970) -> Bool { c.autoUpdate && c.askUpdate && (c.laterVersion != version || now > c.laterUntil) }

    func show(front bring: Bool) {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Cập nhật Dock Studio"
            w.contentViewController = NSHostingController(rootView: AskView()); w.isReleasedWhenClosed = false; w.delegate = self; w.level = .floating; w.center(); window = w
        }
        if bring { front(); window?.makeKeyAndOrderFront(nil) }
        window?.orderFrontRegardless()
    }
    func close() { window?.close() }
    /// Bấm nút bằng phím, để thử đúng đường người dùng đi: Return là Cập nhật ngay, Esc là Để sau.
    func press(_ key: String) {
        guard let w = window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "\r" ? 36 : 53) else { return }
        print("PHIM", w.performKeyEquivalent(with: e)); fflush(stdout)
    }
    /// Đóng bằng nút đỏ cũng là "Để sau".
    func windowWillClose(_ n: Notification) {
        if let r = Updater.shared.release { Store.shared.config.laterVersion = r.version; Store.shared.config.laterUntil = Date().timeIntervalSince1970 + 3 * 86400 }
        Updater.shared.shelve(); let w = window; window = nil; DispatchQueue.main.async { w?.contentViewController = nil }
    }
}

struct AskView: Seen {
    var u = Updater.shared
    @State private var always = true
    @State private var pressed = false
    private var busy: Bool { u.step == .loading || u.step == .checking || pressed && failed == nil }
    private var failed: String? { if case .failed(let t) = u.step { return t }; return nil }
    var seen: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Đã có Dock Studio \(u.release?.version ?? "")").font(.system(size: 20, weight: .semibold))
                    Text("Bạn đang dùng bản \(Updater.current).").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            Group { if u.notes.count > 6 { ScrollView { list }.frame(height: 270) } else { list } }
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let failed { Text(failed).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0xC2410C)).fixedSize(horizontal: false, vertical: true) }
            if u.canInstall {
                SwiftUI.Toggle(isOn: $always) { Text("Các bản sau sẽ tự động cập nhật mà không cần hỏi lại tôi") }.toggleStyle(.checkbox).font(.system(size: 13)).disabled(busy)
            } else {
                Text("Bản đang dùng không tự thay được. Bạn tải về rồi chép đè vào thư mục Applications.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Xem trên GitHub") { if let p = u.release?.page { NSWorkspace.shared.open(p) } }.buttonStyle(.link)
                Spacer()
                if busy { ProgressView().controlSize(.small); Text("Đang cài").font(.system(size: 12.5)).foregroundStyle(.secondary) }
                Button("Để sau") { AskWindow.shared.close() }.keyboardShortcut(.cancelAction)
                Button(u.canInstall ? (failed == nil ? "Cập nhật ngay" : "Thử lại") : "Mở trang tải") { go() }.keyboardShortcut(.defaultAction).disabled(busy)
            }.controlSize(.large)
        }.padding(.horizontal, 24).padding(.bottom, 20).padding(.top, 20).frame(width: 520)
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 7) {
            if u.notes.isEmpty { Text("Chưa đọc được ghi chú của bản này. Bạn xem trên trang GitHub giúp.").foregroundStyle(.secondary) }
            ForEach(u.notes) { l in row(l) }
        }.font(.system(size: 13)).padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func row(_ l: NoteLine) -> some View {
        switch l.kind {
        case .version: Text(l.text).font(.system(size: 15, weight: .semibold)).padding(.top, l.id == 0 ? 0 : 12)
        case .head: Text(l.styled).font(.system(size: 13, weight: .semibold)).padding(.top, l.id == 0 ? 0 : 6)
        case .item: HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.secondary); Text(l.styled).fixedSize(horizontal: false, vertical: true) }
        case .text: Text(l.styled).fixedSize(horizontal: false, vertical: true)
        }
    }
    /// Dấu tick chỉ có hiệu lực khi người dùng bấm cập nhật. Bấm Để sau thì lần tới vẫn hỏi.
    private func go() {
        guard u.canInstall else { if let p = u.release?.page { NSWorkspace.shared.open(p) }; AskWindow.shared.close(); return }
        Store.shared.config.askUpdate = !always; pressed = true; Task { @MainActor in await u.now(); pressed = false }
    }
}
