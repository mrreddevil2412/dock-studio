import SwiftUI
import Observation

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case music, calendar, clock, weather, system, focus, clipboard, voice, capture, pet, quota
    var id: String { rawValue }
    var title: String {
        switch self {
        case .music: "Nhạc"; case .calendar: "Lịch"; case .clock: "Đồng hồ"; case .weather: "Thời tiết"
        case .system: "Hệ thống"; case .focus: "Tập trung"; case .clipboard: "Bảng nhớ tạm"
        case .voice: "Ghi âm"; case .capture: "Chụp và quay màn hình"; case .pet: "Thú nuôi"
        case .quota: "Hạn mức AI"
        }
    }
    var detail: String {
        switch self {
        case .music: "Spotify, Apple Music, YouTube, SoundCloud, VLC… Có lời bài hát với Spotify và Apple Music"
        case .calendar: "Sự kiện kế tiếp, lịch tháng kèm âm lịch"
        case .clock: "Giờ hiện tại và giờ các thành phố khác"
        case .weather: "Nhiệt độ, 12 giờ tới và 5 ngày tới"
        case .system: "CPU, bộ nhớ, pin, ổ đĩa, mạng"
        case .focus: "Hẹn giờ tập trung, thuyền trôi theo phiên"
        case .clipboard: "20 đoạn chữ đã chép gần nhất"
        case .voice: "Ghi micro hoặc tiếng của máy, nghe lại ngay trên dock"
        case .quota: "Claude và Codex đã dùng bao nhiêu, bao giờ làm mới"
        case .pet: "Cho ăn, chơi bóng, vuốt ve bạn nhỏ trên dock"
        case .capture: "Ảnh và video theo vùng, cửa sổ hoặc cả màn hình"
        }
    }
    var symbol: String {
        switch self {
        case .music: "music.note"; case .calendar: "calendar"; case .clock: "clock"; case .weather: "cloud.sun"
        case .system: "cpu"; case .focus: "timer"; case .clipboard: "doc.on.clipboard"
        case .voice: "mic"; case .capture: "camera.viewfinder"; case .pet: "pawprint"
        case .quota: sign("gauge.medium", "gauge")
        }
    }
}

enum HideMode: String, Codable, CaseIterable { case always, dodge, auto
    var title: String { switch self { case .always: "Luôn hiện"; case .dodge: "Né cửa sổ"; case .auto: "Tự ẩn" } }
    var detail: String { switch self {
        case .always: "Dock ở yên trên màn hình, cửa sổ phóng to dừng lại phía trên dock."
        case .dodge: "Dock lặn xuống khi có cửa sổ che chỗ của nó. Chạm mép dưới màn hình để gọi lên."
        case .auto: "Dock chỉ nổi lên khi bạn chạm mép dưới màn hình." } }
}

struct City: Codable, Equatable { var name: String; var lat: Double; var lon: Double }

struct Workspace: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var symbol: String
    var apps: [String]
    var folders: [String]
    var widgets: [WidgetKind]
    var spans: [String: Int]? = nil      // cỡ thẻ theo ô; để trống thì dùng cỡ mặc định
}

struct Config: Codable {
    var theme = ThemeID.ben
    var iconSize = 46.0
    var magnifyOn = true
    var magnify = 1.55
    var hideMode = HideMode.dodge
    var room = RoomMode.full    // chừa chỗ cho dock khi luôn hiện
    var allScreens = false
    var showLabels = true
    var showBoat = true
    var smooth = Smooth.auto    // số hình mỗi giây của cảnh
    var showOtherRunning = true
    var badges = false
    var ring = true            // nhảy khi có thông báo mới
    var replaceDock = false
    var autoUpdate = true      // có tìm bản mới không
    var askUpdate = true       // hỏi trước khi cài
    var laterVersion = ""      // bản người dùng bấm Để sau, và hỏi lại khi nào
    var laterUntil = 0.0
    var updates: UpdateMode {
        get { !autoUpdate ? .off : askUpdate ? .ask : .auto }
        set { autoUpdate = newValue != .off; if newValue != .off { askUpdate = newValue == .ask } }
    }
    var welcomed = false
    var workspaces: [Workspace] = []
    var current = ""
    var city = City(name: "Hà Nội", lat: 21.028, lon: 105.834)
    var worldClocks = ["Asia/Tokyo", "Europe/London", "America/New_York"]
    var focusMinutes = 25
    var shotCopy = true
    var shotDelay = 0
    var recSystemAudio = true
    var recMic = false
    var micID = ""             // để trống là micro mặc định của macOS
    var voiceMic = true
    var voiceSystem = false
    var voiceMemos = true      // đưa bản ghi vào app Ghi âm của macOS
    var recCursor = true
    var addedCapture = false
    var pets: [PetData] = []
    var petSize = 1.0
    var petsHidden = false
    var addedPet = false
}

@Observable final class Store {
    static let shared = Store()
    static let dir: URL = {
        let base = ProcessInfo.processInfo.environment["BEN_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ben")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    private static var file: URL { dir.appendingPathComponent("config.json") }

    var config: Config { didSet { scheduleSave(); onChange?() } }
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var pending: DispatchWorkItem?

    init() {
        config = Self.load()
        if config.workspaces.isEmpty { config.workspaces = Self.seed() }
        if !config.addedCapture { // bản đầu có hai tiện ích này: đặt sẵn vào không gian đang dùng
            let i = config.workspaces.firstIndex { $0.id == config.current } ?? 0
            for k in [WidgetKind.capture, .voice] where !config.workspaces[i].widgets.contains(k) { config.workspaces[i].widgets.append(k) }
            config.addedCapture = true
        }
        if !config.addedPet { // tặng sẵn một chú mèo mướp
            let i = config.workspaces.firstIndex { $0.id == config.current } ?? 0
            if !config.workspaces[i].widgets.contains(.pet) { config.workspaces[i].widgets.append(.pet) }
            if config.pets.isEmpty { config.pets = [PetData(kind: .tabby, name: PetKind.tabby.defaultName)] }
            config.addedPet = true
        }
        if !config.workspaces.contains(where: { $0.id == config.current }) { config.current = config.workspaces[0].id }
    }

    /// Khóa mới thêm ở bản sau lấy giá trị mặc định, không làm mất cấu hình cũ.
    private static func load() -> Config {
        guard let data = try? Data(contentsOf: file) else { return Config() }
        if let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let defData = try? JSONEncoder().encode(Config()),
           let def = try? JSONSerialization.jsonObject(with: defData) as? [String: Any],
           let merged = try? JSONSerialization.data(withJSONObject: def.merging(saved) { $1 }),
           let c = try? JSONDecoder().decode(Config.self, from: merged) { return c }
        // Không đọc được thì giữ lại bản cũ để còn cứu.
        try? data.write(to: dir.appendingPathComponent("config-hong.json"))
        return Config()
    }

    private func scheduleSave() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    func saveNow() {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? e.encode(config) { try? d.write(to: Self.file, options: .atomic) }
    }

    var wsIndex: Int { config.workspaces.firstIndex { $0.id == config.current } ?? 0 }
    var ws: Workspace {
        get { config.workspaces[wsIndex] }
        set { config.workspaces[wsIndex] = newValue }
    }
    var theme: Theme { Theme.all[config.theme]! }

    func nextWorkspace(_ step: Int = 1) {
        let n = config.workspaces.count
        config.current = config.workspaces[(wsIndex + step + n) % n].id
    }

    static func systemDock() -> (apps: [String], folders: [String]) {
        func paths(_ key: String) -> [String] {
            let arr = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
            return arr.compactMap { t in
                guard let td = t["tile-data"] as? [String: Any], let fd = td["file-data"] as? [String: Any],
                      let s = fd["_CFURLString"] as? String, let u = URL(string: s) else { return nil }
                return u.isFileURL ? u.path : s
            }.filter { FileManager.default.fileExists(atPath: $0) }
        }
        return (paths("persistent-apps"), paths("persistent-others"))
    }

    static let finder = "/System/Library/CoreServices/Finder.app"

    private static func seed() -> [Workspace] {
        let d = systemDock()
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
        func have(_ names: [String]) -> [String] {
            [finder] + names.flatMap { ["/Applications/\($0).app", "/System/Applications/\($0).app", "/System/Applications/Utilities/\($0).app", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/\($0).app"] }
                .filter { FileManager.default.fileExists(atPath: $0) }
        }
        var list = [Workspace(name: "Hằng ngày", symbol: "sun.max", apps: [finder] + d.apps.filter { $0 != finder },
                              folders: d.folders.isEmpty ? [downloads] : d.folders, widgets: [.music, .calendar, .clock, .weather])]
        let design = have(["Figma Beta", "Figma", "Spline", "Blender", "SF Symbols beta", "Google Chrome", "Preview"])
        if design.count > 3 { list.append(Workspace(name: "Thiết kế", symbol: "paintbrush.pointed", apps: design, folders: [downloads], widgets: [.music, .focus, .clipboard, .clock])) }
        let code = have(["Claude", "Xcode", "Visual Studio Code", "Terminal", "Google Chrome", "Notion"])
        if code.count > 3 { list.append(Workspace(name: "Lập trình", symbol: "chevron.left.forwardslash.chevron.right", apps: code, folders: [downloads], widgets: [.music, .system, .focus, .clock])) }
        return list
    }
}
