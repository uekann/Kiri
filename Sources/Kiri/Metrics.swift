import Darwin
import Foundation
import IOKit.ps

struct Gauge: Equatable {
    var fraction: Double
    var detail: String
    var percent: String { String(Int((fraction * 100).rounded())) + "%" }
    init(_ fraction: Double, _ detail: String = "") {
        self.fraction = max(0, min(1, fraction))
        self.detail = detail
    }
}
struct Power: Equatable {
    var level: Gauge?
    var onBattery = false
    var charging = false
    static func read() -> Power {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return Power() }
        for ps in list {
            guard let dict = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                let n = dict[kIOPSCurrentCapacityKey] as? Int, let total = dict[kIOPSMaxCapacityKey] as? Int,
                total > 0
            else { continue }
            let battery = (dict[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue
            let charging = dict[kIOPSIsChargingKey] as? Bool ?? false
            return Power(
                level: Gauge(Double(n) / Double(total), charging ? "充電中" : (battery ? "バッテリー" : "電源接続中")),
                onBattery: battery, charging: charging)
        }
        return Power()
    }
}
struct Throughput: Equatable {
    var down: Double
    var up: Double
    static func format(_ n: Double) -> String {
        n >= 1e6 ? String(format: "%.1f MB/s", n / 1e6) : String(format: "%.0f KB/s", n / 1000)
    }
}
struct Metrics {
    private var previousTicks: (UInt32, UInt32, UInt32, UInt32)?
    private var bytes: (TimeInterval, UInt64, UInt64)?
    mutating func cpu() -> Gauge? {
        var data = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: data) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &data) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = data.cpu_ticks
        defer { previousTicks = t }
        guard let p = previousTicks else { return nil }
        let busy = Double(t.0 &- p.0) + Double(t.1 &- p.1) + Double(t.3 &- p.3)
        return Gauge(busy / max(1, busy + Double(t.2 &- p.2)))
    }
    static func memory() -> Gauge? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let pages =
            Double(vm.internal_page_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
            - Double(vm.purgeable_count)
        let used = min(total, max(0, pages * Double(vm_kernel_page_size)))
        return Gauge(used / total, String(format: "%.1f / %.0f GB", used / 1_073_741_824, total / 1_073_741_824))
    }
    static func disk() -> Gauge? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let stats = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
            let total = stats.volumeTotalCapacity, let free = stats.volumeAvailableCapacity, total > 0
        else { return nil }
        let used = Double(total - free)
        return Gauge(used / Double(total), String(format: "%.0f / %.0f GB", used / 1e9, Double(total) / 1e9))
    }
    mutating func network() -> Throughput? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var data = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &data, &len, nil, 0) == 0 else { return nil }
        var down: UInt64 = 0
        var up: UInt64 = 0
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr2>.size <= len {
                let m = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard m.ifm_msglen > 0 else { break }
                defer { offset += Int(m.ifm_msglen) }
                guard m.ifm_type == RTM_IFINFO2, m.ifm_flags & IFF_UP != 0 else { continue }
                var buf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(m.ifm_index), &buf) != nil, String(cString: buf).hasPrefix("en") else {
                    continue
                }
                down &+= m.ifm_data.ifi_ibytes
                up &+= m.ifm_data.ifi_obytes
            }
        }
        let time = ProcessInfo.processInfo.systemUptime
        defer { bytes = (time, down, up) }
        guard let last = bytes, time - last.0 >= 0.1, down >= last.1, up >= last.2 else { return nil }
        return Throughput(down: Double(down - last.1) / (time - last.0), up: Double(up - last.2) / (time - last.0))
    }
}
