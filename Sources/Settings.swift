import Foundation
import Combine
import CoreGraphics

enum DisplayStyle: String, CaseIterable, Identifiable {
    case labels, values, icons
    var id: String { rawValue }
    var title: String { tr("style.\(rawValue)") }
}

enum MemoryMode: String, CaseIterable, Identifiable {
    case used, pressure
    var id: String { rawValue }
    var title: String { tr("memory.\(rawValue)") }
}

enum DiskMode: String, CaseIterable, Identifiable {
    case used, free, activity
    var id: String { rawValue }
    var title: String { tr("disk.\(rawValue)") }
}

enum TextSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var title: String { tr("size.\(rawValue)") }
    var points: CGFloat {
        switch self {
        case .small: 10
        case .medium: 12
        case .large: 13
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let intervals: [Double] = [1, 2, 5, 10]

    private let defaults = UserDefaults.standard
    private enum Key {
        static let language = "language", interval = "interval", style = "style", size = "textSize",
                   colorize = "colorize", memoryMode = "memoryMode", diskMode = "diskMode", warning = "warningThreshold", critical = "criticalThreshold"
        static func show(_ m: Metric) -> String { "show.\(m.rawValue)" }
        static var all: [String] { [language, interval, style, size, colorize, memoryMode, diskMode, warning, critical] + Metric.allCases.map(show) }
    }

    @Published var language = "system" {
        didSet { defaults.set(language, forKey: Key.language); L10n.apply(language) }
    }
    @Published var visible: [Metric: Bool] = [:] {
        didSet { for (m, v) in visible { defaults.set(v, forKey: Key.show(m)) } }
    }
    @Published var interval: Double = 2 {
        didSet { defaults.set(interval, forKey: Key.interval) }
    }
    @Published var style: DisplayStyle = .labels {
        didSet { defaults.set(style.rawValue, forKey: Key.style) }
    }
    @Published var textSize: TextSize = .medium {
        didSet { defaults.set(textSize.rawValue, forKey: Key.size) }
    }
    @Published var memoryMode: MemoryMode = .used {
        didSet { defaults.set(memoryMode.rawValue, forKey: Key.memoryMode) }
    }
    @Published var diskMode: DiskMode = .used {
        didSet { defaults.set(diskMode.rawValue, forKey: Key.diskMode) }
    }
    @Published var colorize = true {
        didSet { defaults.set(colorize, forKey: Key.colorize) }
    }
    @Published var warningThreshold: Double = 75 {
        didSet {
            defaults.set(warningThreshold, forKey: Key.warning)
            if criticalThreshold <= warningThreshold { criticalThreshold = min(warningThreshold + 5, 100) }
        }
    }
    @Published var criticalThreshold: Double = 90 {
        didSet {
            defaults.set(criticalThreshold, forKey: Key.critical)
            if warningThreshold >= criticalThreshold { warningThreshold = max(criticalThreshold - 5, 0) }
        }
    }

    private init() { load() }

    func isVisible(_ m: Metric) -> Bool { visible[m] ?? m.defaultVisible }
    func setVisible(_ m: Metric, _ value: Bool) { visible[m] = value }

    func resetToDefaults() {
        Key.all.forEach(defaults.removeObject(forKey:))
        load()
    }

    /// Reads stored values, falling back to defaults.
    private func load() {
        language = defaults.string(forKey: Key.language) ?? "system"
        L10n.apply(language)
        visible = Dictionary(uniqueKeysWithValues: Metric.allCases.map {
            ($0, defaults.object(forKey: Key.show($0)) as? Bool ?? $0.defaultVisible)
        })
        let i = defaults.double(forKey: Key.interval)
        interval = Self.intervals.contains(i) ? i : 2
        style = DisplayStyle(rawValue: defaults.string(forKey: Key.style) ?? "") ?? .labels
        textSize = TextSize(rawValue: defaults.string(forKey: Key.size) ?? "") ?? .medium
        colorize = defaults.object(forKey: Key.colorize) as? Bool ?? true
        memoryMode = MemoryMode(rawValue: defaults.string(forKey: Key.memoryMode) ?? "") ?? .used
        diskMode = DiskMode(rawValue: defaults.string(forKey: Key.diskMode) ?? "") ?? .used
        warningThreshold = defaults.object(forKey: Key.warning) as? Double ?? 75
        criticalThreshold = defaults.object(forKey: Key.critical) as? Double ?? 90
    }
}
