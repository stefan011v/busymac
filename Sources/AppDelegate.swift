import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let settings = AppSettings.shared
    private let cpu = CPUSampler()
    private let diskActivity = DiskActivitySampler()
    private var diskRate: (read: Double, write: Double)?
    private var diskActivityItem: NSMenuItem?
    private let settingsWindow = SettingsWindowController()
    private var timer: Timer?
    private var timerInterval: Double = 0
    private var readings: [Metric: Reading] = [:]
    private var detailItems: [Metric: NSMenuItem] = [:]
    private var pressureItem: NSMenuItem?
    private var pressure: (percent: Double, level: PressureLevel)?
    private var language = ""
    private var cancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = cpu.sample() // first samples, so the next ones have something to compare to
        _ = diskActivity.sample()
        language = settings.language
        memoryMode = settings.memoryMode
        buildMenu()
        refresh()
        startTimer()

        // objectWillChange fires before the value is stored, so apply on the next run loop pass.
        cancellable = settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.settingsChanged() }
        }
    }

    /// Opening the app again (Finder, Launchpad, Spotlight) while it runs shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    private var memoryMode: MemoryMode?

    private func settingsChanged() {
        if settings.interval != timerInterval { startTimer() }
        if settings.memoryMode != memoryMode {
            memoryMode = settings.memoryMode
            refreshMemoryOnly()
        }
        if settings.language != language {
            language = settings.language
            buildMenu()
            settingsWindow.updateTitle()
        }
        updateStatusTitle()
    }

    // MARK: Timer

    private func startTimer() {
        timer?.invalidate()
        timerInterval = settings.interval
        let t = Timer(timeInterval: timerInterval, target: self,
                      selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = timerInterval * 0.1
        RunLoop.main.add(t, forMode: .common) // keeps updating while the menu is open
        timer = t
    }

    @objc private func tick() { refresh() }

    private func refresh() {
        var r: [Metric: Reading] = [:]

        if let v = cpu.sample() {
            r[.cpu] = Reading(percent: v, detail: String(format: "%.1f%%", v))
        }
        if let v = gpuUsage() {
            r[.gpu] = Reading(percent: v, detail: String(format: "%.0f%%", v))
        }
        pressure = memoryPressure()
        if let m = memoryUsage(), m.total > 0 {
            let p = Double(m.used) / Double(m.total) * 100
            var reading = Reading(percent: p, detail: "\(formatBytes(Int64(m.used))) / \(formatBytes(Int64(m.total)))  (\(Int(p.rounded()))%)")
            if settings.memoryMode == .pressure, let pressure {
                reading.percent = pressure.percent
                reading.pressureLevel = pressure.level
            }
            r[.ram] = reading
        }
        diskRate = diskActivity.sample()
        if let d = diskUsage() {
            let p = Double(d.used) / Double(d.total) * 100
            var reading = Reading(percent: p, detail: "\(formatBytes(d.used)) / \(formatBytes(d.total))  (\(Int(p.rounded()))%)")
            reading.freeBytes = d.total - d.used
            r[.disk] = reading
        }
        if let b = batteryStatus() {
            r[.battery] = Reading(percent: b.level, detail: "", charging: b.charging)
        }

        readings = r
        updateStatusTitle()
        updateDetailItems()
    }

    /// Re-reads only memory, so switching modes shows up at once
    /// (a full refresh would also take an early CPU sample).
    private func refreshMemoryOnly() {
        pressure = memoryPressure()
        guard var reading = readings[.ram], let m = memoryUsage(), m.total > 0 else { return }
        reading.percent = Double(m.used) / Double(m.total) * 100
        reading.pressureLevel = nil
        if settings.memoryMode == .pressure, let pressure {
            reading.percent = pressure.percent
            reading.pressureLevel = pressure.level
        }
        readings[.ram] = reading
        updateDetailItems()
    }

    // MARK: Menu bar

    private func updateStatusTitle() {
        guard let button = statusItem.button else { return }
        let visible = Metric.allCases.filter { settings.isVisible($0) && readings[$0] != nil }

        if visible.isEmpty {
            button.attributedTitle = NSAttributedString()
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "BusyMac")
            return
        }
        button.image = nil

        let size = settings.textSize.points
        let labelFont = NSFont.systemFont(ofSize: size - 3, weight: .semibold)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let title = NSMutableAttributedString()

        for (i, metric) in visible.enumerated() {
            guard let reading = readings[metric] else { continue }
            if i > 0 { title.append(NSAttributedString(string: settings.style == .values ? " " : "  ")) }

            switch settings.style {
            case .labels:
                title.append(NSAttributedString(string: metric.short + " ", attributes: [
                    .font: labelFont, .baselineOffset: 1,
                ]))
            case .icons:
                if let icon = StatusIcons.icon(for: metric, reading: reading, pointSize: size) {
                    let attachment = NSTextAttachment()
                    attachment.image = icon
                    attachment.bounds = CGRect(x: 0, y: (valueFont.capHeight - icon.size.height) / 2,
                                               width: icon.size.width, height: icon.size.height)
                    title.append(NSAttributedString(attachment: attachment))
                    title.append(NSAttributedString(string: "\u{2009}", attributes: [.font: valueFont]))
                }
            case .values:
                break
            }

            if metric == .disk && settings.diskMode == .activity {
                // "R 12M W 340K", each value padded to the same width so the bar does not jump
                let rate = diskRate ?? (0, 0)
                for (label, bytes) in [("R", rate.read), ("W", rate.write)] {
                    title.append(NSAttributedString(string: (label == "W" ? " " : "") + label + "\u{2009}",
                                                    attributes: [.font: labelFont, .baselineOffset: 1]))
                    let text = formatRateShort(bytes)
                    // pad after the number, so each label stays next to its value
                    title.append(NSAttributedString(string: text + String(repeating: "\u{2007}", count: max(0, 4 - text.count)),
                                                    attributes: [.font: valueFont]))
                }
                continue
            }

            let value = min(max(Int(reading.percent.rounded()), 0), 100)
            // U+2007 "figure space" is as wide as a digit, so the text does not jump around
            var padded = String(repeating: "\u{2007}", count: max(0, 3 - String(value).count)) + "\(value)%"
            if metric == .disk && settings.diskMode == .free, let free = reading.freeBytes {
                padded = formatBytesShort(free) // still colored by how full the disk is
            }
            var attrs: [NSAttributedString.Key: Any] = [.font: valueFont]
            if settings.colorize, let level = reading.pressureLevel {
                // Pressure mode: follow the system's level, like Activity Monitor
                if level == .critical { attrs[.foregroundColor] = NSColor.systemRed }
                else if level == .warning { attrs[.foregroundColor] = NSColor.systemOrange }
            } else if settings.colorize && metric.warnsWhenHigh {
                if Double(value) >= settings.criticalThreshold { attrs[.foregroundColor] = NSColor.systemRed }
                else if Double(value) >= settings.warningThreshold { attrs[.foregroundColor] = NSColor.systemOrange }
            }
            title.append(NSAttributedString(string: padded, attributes: attrs))
        }
        button.attributedTitle = title
        button.toolTip = visible.compactMap { m in readings[m].map { "\(m.name): \(Int($0.percent.rounded()))%" } }
            .joined(separator: "\n")
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "BusyMac", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        detailItems = [:]
        for metric in Metric.allCases {
            let item = NSMenuItem(title: metric.name, action: nil, keyEquivalent: "")
            item.isEnabled = false
            detailItems[metric] = item
            menu.addItem(item)
            if metric == .ram {
                let p = NSMenuItem(title: tr("memory.pressure"), action: nil, keyEquivalent: "")
                p.isEnabled = false
                pressureItem = p
                menu.addItem(p)
            }
            if metric == .disk {
                let a = NSMenuItem(title: tr("disk.activityTitle"), action: nil, keyEquivalent: "")
                a.isEnabled = false
                diskActivityItem = a
                menu.addItem(a)
            }
        }
        menu.addItem(.separator())

        let showMenu = NSMenu()
        for metric in Metric.allCases {
            let item = NSMenuItem(title: metric.name, action: #selector(toggleMetric(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = metric.rawValue
            showMenu.addItem(item)
        }
        let showItem = NSMenuItem(title: tr("menu.showInBar"), action: nil, keyEquivalent: "")
        showItem.submenu = showMenu
        menu.addItem(showItem)

        let settingsItem = NSMenuItem(title: tr("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let activity = NSMenuItem(title: tr("menu.activityMonitor"), action: #selector(openActivityMonitor), keyEquivalent: "")
        activity.target = self
        menu.addItem(activity)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        updateDetailItems()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateDetailItems()
        for item in menu.items {
            item.submenu?.items.forEach { sub in
                if let raw = sub.representedObject as? String, let m = Metric(rawValue: raw) {
                    sub.state = settings.isVisible(m) ? .on : .off
                }
            }
        }
    }

    private func updateDetailItems() {
        if let diskActivityItem {
            diskActivityItem.isHidden = diskRate == nil
            if let diskRate {
                diskActivityItem.attributedTitle = detailTitle(
                    tr("disk.activityTitle"),
                    "\(tr("disk.read")) \(formatRate(diskRate.read))  · \(tr("disk.write")) \(formatRate(diskRate.write))")
            }
        }
        if let pressureItem {
            pressureItem.isHidden = pressure == nil
            if let pressure {
                pressureItem.attributedTitle = detailTitle(tr("memory.pressure"),
                                                           "\(Int(pressure.percent))%  · \(pressure.level.title)")
            }
        }
        for metric in Metric.allCases {
            guard let item = detailItems[metric] else { continue }
            guard var reading = readings[metric] else {
                item.isHidden = true // e.g. a Mac without a battery
                continue
            }
            if metric == .battery {
                reading.detail = String(format: "%.0f%%", reading.percent) + (reading.charging ? "  ⚡︎ " + tr("battery.charging") : "")
            }
            if metric == .disk, let free = reading.freeBytes {
                reading.detail += "  · " + tr("disk.freeSuffix", formatBytes(free))
            }
            item.isHidden = false
            item.attributedTitle = detailTitle(metric.name, reading.detail)
        }
    }

    private func detailTitle(_ name: String, _ value: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 300)]
        let s = NSMutableAttributedString(string: "\(name)\t", attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
        s.append(NSAttributedString(string: value, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]))
        return s
    }

    // MARK: Actions

    @objc private func toggleMetric(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Metric(rawValue: raw) else { return }
        settings.setVisible(m, !settings.isVisible(m))
    }

    @objc private func openSettings() { settingsWindow.show() }

    @objc private func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

/// SF Symbols for the "icon and value" style, tinted at draw time
/// so they follow the menu bar's light or dark appearance.
@MainActor
enum StatusIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for metric: Metric, reading: Reading, pointSize: CGFloat) -> NSImage? {
        let candidates: [String]
        switch metric {
        case .cpu: candidates = ["cpu"]
        case .gpu: candidates = ["gpu", "display"]
        case .ram: candidates = ["memorychip"]
        case .disk: candidates = ["internaldrive"]
        case .battery:
            if reading.charging { candidates = ["battery.100percent.bolt"]; break }
            let step = [0, 25, 50, 75, 100].min { abs(Double($0) - reading.percent) < abs(Double($1) - reading.percent) } ?? 100
            candidates = ["battery.\(step)percent", "battery.100percent"]
        }
        for name in candidates {
            let key = "\(name)@\(pointSize)"
            if let cached = cache[key] { return cached }
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: metric.name)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium)) else { continue }
            let image = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                NSColor.labelColor.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            cache[key] = image
            return image
        }
        return nil
    }
}
