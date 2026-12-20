import Foundation
import IOKit
import IOKit.ps

enum Metric: String, CaseIterable, Identifiable {
    case cpu, gpu, ram, disk, battery

    var id: String { rawValue }

    /// Short label shown in the menu bar (same in every language).
    var short: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .ram: "RAM"
        case .disk: "SSD"
        case .battery: "BAT"
        }
    }

    var name: String { tr("metric.\(rawValue)") }

    var defaultVisible: Bool { self != .battery }

    /// A full battery is good news, so it is never highlighted.
    var warnsWhenHigh: Bool { self != .battery }
}

struct Reading {
    var percent: Double
    var detail: String
    var charging = false
    /// Set for RAM in "memory pressure" mode: the system's own level decides the color.
    var pressureLevel: PressureLevel?
    /// Free bytes, for the disk.
    var freeBytes: Int64?
}

/// Disk read/write speed: byte counters of every block storage driver, compared between samples.
final class DiskActivitySampler {
    private var last: (read: UInt64, write: UInt64, time: TimeInterval)?

    func sample() -> (read: Double, write: Double)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0, write: UInt64 = 0
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            if let stats = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                write += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }

        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (read, write, now) }
        guard let last, now > last.time else { return nil }
        let seconds = now - last.time
        // Counters drop when a disk is ejected; treat that as no activity.
        let r = read >= last.read ? Double(read - last.read) : 0
        let w = write >= last.write ? Double(write - last.write) : 0
        return (r / seconds, w / seconds)
    }
}

/// The kernel's memory pressure level, the same one Activity Monitor colors its graph by.
enum PressureLevel: Int32 {
    case normal = 1, warning = 2, critical = 4
    var title: String {
        switch self {
        case .normal: tr("pressure.normal")
        case .warning: tr("pressure.warning")
        case .critical: tr("pressure.critical")
        }
    }
}

/// Memory pressure as a percentage (100 minus the kernel's "free memory level") plus its level.
func memoryPressure() -> (percent: Double, level: PressureLevel)? {
    var free: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("kern.memorystatus_level", &free, &size, nil, 0) == 0 else { return nil }
    var level: Int32 = 1
    size = MemoryLayout<Int32>.size
    _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
    return (Double(min(max(100 - free, 0), 100)), PressureLevel(rawValue: level) ?? .normal)
}

/// CPU: difference in ticks between two samples, across all cores.
final class CPUSampler {
    private var previous: [UInt32]?

    func sample() -> Double? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let current = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        defer { previous = current }
        guard let previous, previous.count == current.count else { return nil }

        let states = Int(CPU_STATE_MAX)
        var busy: UInt64 = 0, total: UInt64 = 0
        for cpu in 0..<Int(cpuCount) {
            for state in 0..<states {
                let i = cpu * states + state
                let delta = UInt64(current[i] &- previous[i])
                total += delta
                if state != Int(CPU_STATE_IDLE) { busy += delta }
            }
        }
        return total > 0 ? Double(busy) / Double(total) * 100 : nil
    }
}

/// RAM: matches "Memory Used" in Activity Monitor (app memory + wired + compressed).
func memoryUsage() -> (used: UInt64, total: UInt64)? {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return nil }

    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    let page = UInt64(pageSize)

    let internalPages = UInt64(stats.internal_page_count)
    let purgeablePages = UInt64(stats.purgeable_count)
    let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
    let usedPages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
    return (usedPages * page, ProcessInfo.processInfo.physicalMemory)
}

/// Disk: usage of the startup volume.
func diskUsage() -> (used: Int64, total: Int64)? {
    let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
    guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
          let total = values.volumeTotalCapacity,
          let free = values.volumeAvailableCapacityForImportantUsage,
          total > 0 else { return nil }
    return (Int64(total) - free, Int64(total))
}

/// GPU: "Device Utilization %" reported by the IOAccelerator driver (no root needed).
func gpuUsage() -> Double? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                       &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }

    var result: Double?
    var entry = IOIteratorNext(iterator)
    while entry != 0 {
        var props: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let dict = props?.takeRetainedValue() as? [String: Any],
           let perf = dict["PerformanceStatistics"] as? [String: Any],
           let value = perf["Device Utilization %"] as? NSNumber {
            result = max(result ?? 0, value.doubleValue)
        }
        IOObjectRelease(entry)
        entry = IOIteratorNext(iterator)
    }
    return result
}

/// Battery: charge level and whether it is charging.
func batteryStatus() -> (level: Double, charging: Bool)? {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in sources {
        guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
              let current = desc[kIOPSCurrentCapacityKey] as? Int,
              let maximum = desc[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
        let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
        return (Double(current) / Double(maximum) * 100, charging)
    }
    return nil
}

/// Compact speed for the menu bar: "0K", "340K", "4.2M", "85M", "1.2G" (per second).
func formatRateShort(_ bytesPerSecond: Double) -> String {
    let kb = bytesPerSecond / 1000
    if kb < 1000 { return String(format: "%.0fK", kb) }
    let mb = kb / 1000
    if mb < 10 { return String(format: "%.1fM", mb) }
    if mb < 1000 { return String(format: "%.0fM", mb) }
    return String(format: "%.1fG", mb / 1000)
}

/// Full speed for the menu: "12.3 MB/s".
func formatRate(_ bytesPerSecond: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .decimal) + "/s"
}

/// Compact size for the menu bar: "64 GB", "1.2 TB".
func formatBytesShort(_ bytes: Int64) -> String {
    let gb = Double(bytes) / 1_000_000_000
    return gb >= 1000 ? String(format: "%.1f TB", gb / 1000) : String(format: "%.0f GB", gb)
}

func formatBytes(_ bytes: Int64) -> String {
    let gb = Double(bytes) / 1_000_000_000
    return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
}
