import Darwin
import Foundation
import IOKit

/// The counters of macOS, all of them readable without administrator rights.
enum Meters {
    static func value<Value: BitwiseCopyable>(_ name: String, _ initial: Value) -> Value? {
        var value = initial, size = MemoryLayout<Value>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &buffer, &size, nil, 0) == 0 ? String(cString: buffer) : nil
    }

    // MARK: Processor and memory

    private static let host = mach_host_self()

    /// Ticks of every core: user, system, idle, nice.
    static func ticks() -> [[UInt32]] {
        var count: natural_t = 0, info: processor_info_array_t?, size: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.size)) }
        return (0..<Int(count)).map { core in (0..<4).map { UInt32(bitPattern: info[core * 4 + $0]) } }
    }

    static func loads(from old: [[UInt32]], to new: [[UInt32]]) -> [CoreLoad] {
        guard old.count == new.count else { return new.map { _ in CoreLoad(programs: 0, system: 0) } }
        return zip(old, new).map { old, new in
            // The counters are short and start over.
            let spent = zip(old, new).map { Double($1 &- $0) }, all = max(1, spent.reduce(0, +))
            return CoreLoad(programs: (spent[0] + spent[3]) / all, system: spent[1] / all)
        }
    }

    static func memory() -> Memory {
        var stats = vm_statistics64(), size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics64(host, HOST_VM_INFO64, $0, &size) }
        }
        guard result == KERN_SUCCESS else { return Memory() }
        func bytes(_ pages: Int64) -> Double { Double(max(0, pages)) * Double(getpagesize()) }
        return Memory(system: bytes(Int64(stats.wire_count)),
                      programs: bytes(Int64(stats.internal_page_count) - Int64(stats.purgeable_count)),
                      compressed: bytes(Int64(stats.compressor_page_count)),
                      cache: bytes(Int64(stats.external_page_count) + Int64(stats.purgeable_count)),
                      swap: Double(value("vm.swapusage", xsw_usage())?.xsu_used ?? 0),
                      // 1 is normal, 2 is a warning, 4 is critical.
                      isShort: (value("kern.memorystatus_vm_pressure_level", Int32(0)) ?? 1) > 1)
    }

    // MARK: Devices

    private static func services(_ matching: CFDictionary) -> [io_registry_entry_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        return Array(IteratorSequence(AnyIterator { let next = IOIteratorNext(iterator); return next == 0 ? nil : next }))
    }

    static func property(_ key: String, of className: String) -> [Any] {
        services(IOServiceMatching(className)).compactMap { service in
            defer { IOObjectRelease(service) }
            return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
    }

    static func gpu() -> Double? {
        property("PerformanceStatistics", of: "IOAccelerator").compactMap { (($0 as? [String: Any])?["Device Utilization %"] as? NSNumber)?.doubleValue }.max().map { $0 / 100 }
    }

    static func disk() -> (read: Double, written: Double) {
        property("Statistics", of: "IOBlockStorageDriver").compactMap { $0 as? [String: Any] }.reduce((0, 0)) { sum, disk in
            (sum.0 + ((disk["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0), sum.1 + ((disk["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0))
        }
    }

    /// Wi-Fi and cables. What goes inside the Mac or through a VPN tunnel would be counted twice.
    static func network() -> (received: Double, sent: Double) {
        var path: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&path, 6, nil, &size, nil, 0) == 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&path, 6, &buffer, &size, nil, 0) == 0 else { return (0, 0) }
        var received = 0.0, sent = 0.0, offset = 0
        buffer.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    // The name stands right behind the numbers. Asking macOS for it takes longer than everything else here together.
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self), name = offset + MemoryLayout<if_msghdr2>.size + 8
                    if name + 1 < size, raw[name] == UInt8(ascii: "e"), raw[name + 1] == UInt8(ascii: "n") {
                        received += Double(message.ifm_data.ifi_ibytes)
                        sent += Double(message.ifm_data.ifi_obytes)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (received, sent)
    }

    /// What the whole Mac draws right now. Only laptops report it.
    static func watts() -> Double? {
        guard let power = property("PowerTelemetryData", of: "AppleSmartBattery").first as? [String: Any] else { return nil }
        return ["SystemLoad", "SystemPowerIn"].compactMap { (power[$0] as? NSNumber)?.doubleValue }.first { $0 > 0 && $0 < 1_000_000 }.map { $0 / 1000 }
    }

    // MARK: The machine

    static func machine() -> Machine {
        let count = Int(value("hw.logicalcpu", Int32(0)) ?? 1), fast = Int(value("hw.perflevel0.logicalcpu", Int32(0)) ?? Int32(count))
        // The registry knows the kind of every core. Without it: Apple puts the efficient ones first.
        var efficient: [Int] = []
        for service in services(IOServiceMatching("IOPlatformDevice")) {
            defer { IOObjectRelease(service) }
            func read(_ key: String) -> Data? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data }
            guard let kind = read("cluster-type"), let id = read("logical-cpu-id") ?? read("cpu-id"), let index = id.first else { continue }
            if kind.first == UInt8(ascii: "E") { efficient.append(Int(index)) }
        }
        if efficient.count != count - fast { efficient = Array(0..<max(0, count - fast)) }
        let chip = (text("machdep.cpu.brand_string") ?? "Mac").replacing("Apple ", with: "")
        let gpu = property("gpu-core-count", of: "IOAccelerator").compactMap { ($0 as? NSNumber)?.intValue }.max() ?? 0
        return Machine(chip: chip, memory: Double(ProcessInfo.processInfo.physicalMemory),
                       fast: (0..<count).filter { !efficient.contains($0) }, efficient: efficient.sorted(), gpuCores: gpu)
    }
}

/// The sensors on the chip. macOS has no public way to read them, so any part that is missing means no temperature.
final class Thermometer {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double

    private let client: AnyObject, sensors: [AnyObject], event: Event, value: Value
    private static let kind: Int32 = 15

    init?() {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        func function<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = function("IOHIDEventSystemClientCreate", Create.self), let match = function("IOHIDEventSystemClientSetMatching", Match.self),
              let services = function("IOHIDEventSystemClientCopyServices", Services.self), let property = function("IOHIDServiceClientCopyProperty", Property.self),
              let event = function("IOHIDServiceClientCopyEvent", Event.self), let value = function("IOHIDEventGetFloatValue", Value.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        _ = match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        sensors = (services(client)?.takeRetainedValue() as? [AnyObject] ?? []).filter {
            (property($0, "Product" as CFString)?.takeRetainedValue() as? String)?.contains("tdie") == true
        }
        guard !sensors.isEmpty else { return nil }
        (self.client, self.event, self.value) = (client, event, value)
    }

    /// The hottest place of the chip.
    func read() -> Double? {
        sensors.compactMap { event($0, Int64(Self.kind), 0, 0)?.takeRetainedValue() }.map { value($0, Self.kind << 16) }.filter { $0 > 0 && $0 < 150 }.max()
    }
}
