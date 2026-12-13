import Foundation
import IOBluetooth
import IOKit

/// 蓝牙设备电量读取器：枚举已配对蓝牙设备并尽力读取电量（无状态，可从任意线程调用）。
///
/// **macOS 27.2.1 本机实证（2026-12-12，AirPods Max / BLE 鼠标 / BLE 键盘三台设备全路径测试）**：
/// - Apple 音频设备（AirPods 系）：唯一可行路径是加载私有
///   `BluetoothManager.framework`——它给 `IOBluetoothDevice` 注入 ObjC 分类方法
///   `batteryPercentSingle/Left/Right/Case`（系统蓝牙菜单即此机制；AirPods Max 实读 46%）。
///   老博客流传的 `rawBatteryLevel` 等 selector 在新系统上已不存在。
/// - 苹果外设（Magic Mouse/Keyboard）：走 IOKit 公开 API——
///   `AppleDeviceManagementHIDEventService` 注册表节点的 `BatteryPercent*`，按设备地址对齐。
/// - 第三方 BLE 鼠标/键盘：固件不通过 HID 上报电量、系统独占 GATT 连接、
///   旧版缓存字段已删——**平台级读不到**，电量为 nil（UI 显示「电量未知」）。
///
/// 性能：私有框架只加载一次（`dispatch_once` 语义的 static let）；读取全是进程内同步调用。
/// 安全：调用注入 selector 前做三重防御（框架已加载 + `responds(to:)` + 返回类型为整型），
/// 任一不满足即视为读不到，绝不按猜测的 ABI 调用；不向日志写入任何设备信息。
final class BluetoothBatteryReader: BluetoothBatteryReading, BluetoothPageBatteryProviding {

    /// 实验性兜底：系统设置蓝牙页电量（设备名 → 电量）。
    /// macOS 不向第三方 App 提供 BLE HID 电量，此闭包由 SystemBluetoothPageReader 提供；
    /// 未开启时为 nil（零开销）。只在监控队列上读写。
    var pageBatteryProvider: (() -> [String: Int])? {
        didSet {
            if pageBatteryProvider == nil { pageCache.clear() }
        }
    }

    /// 页面电量缓存：AX 单次约 175ms，设备列表每 5 秒刷新，必须限频。
    private var pageCache = PageBatteryCache()

    init() {}

    /// 一轮快照：全部已配对设备（含未连接；调用方按需过滤）。
    func snapshot() -> [BluetoothDeviceBattery] {
        let hidPercents = Self.appleHIDBatteryPercents()
        var devices: [BluetoothDeviceBattery] = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .compactMap { device -> BluetoothDeviceBattery? in
                guard let address = device.addressString else { return nil }
                let name = device.name ?? address
                let connected = device.isConnected()
                let readings = Self.injectedReadings(of: device)
                var resolved = BluetoothBatteryResolve.resolve(single: readings.single, left: readings.left,
                                                               right: readings.right,
                                                               casePercent: readings.casePercent)
                // 注入路径读不到（如 Magic 外设）：回退 IOKit 注册表节点
                if resolved.percent == nil,
                    let hid = hidPercents[BatteryAlertNotification.normalizedDeviceID(address)] {
                    resolved = (hid, [BluetoothBatteryPartKey.single: hid])
                }
                return BluetoothDeviceBattery(id: address, name: name, connected: connected,
                                              batteryPercent: resolved.percent, parts: resolved.parts)
            }
        // 最后兜底：读不到电量的已连接设备，用系统设置蓝牙页上的显示值补齐
        if let provider = pageBatteryProvider {
            let pageValues = pageCache.values(now: Date()) { provider() }
            devices = BluetoothPageBatteryParsing.apply(pageBatteries: pageValues, to: devices)
        }
        return devices
    }

    // MARK: - BluetoothManager 注入路径（Apple 音频设备）

    /// 私有框架只加载一次：注入的分类方法在首次读取前就绪；加载失败则整条路径静默降级。
    private static let injectedFrameworkLoaded: Bool = {
        Bundle(path: "/System/Library/PrivateFrameworks/BluetoothManager.framework")?.load() ?? false
    }()

    private struct InjectedReadings {
        var single: Int?
        var left: Int?
        var right: Int?
        var casePercent: Int?
    }

    private static func injectedReadings(of device: IOBluetoothDevice) -> InjectedReadings {
        InjectedReadings(single: injectedInt(device, "batteryPercentSingle"),
                         left: injectedInt(device, "batteryPercentLeft"),
                         right: injectedInt(device, "batteryPercentRight"),
                         casePercent: injectedInt(device, "batteryPercentCase"))
    }

    /// 允许按整型调用的返回类型编码（int/unsigned/short/char/bool 及 64 位变体）。
    private static let integerReturnEncodings: Set<Character> = ["i", "I", "q", "Q", "s", "S", "c", "C", "B", "b"]

    /// 防御式读取注入的整型 selector：框架未加载 / 不响应 / 返回类型非整型 一律 nil。
    /// 真机实证这些 selector 返回 32 位整数（AirPods Max：Single=46，其余=0）。
    /// `methodSignature(for:)` 在 Swift 中不可用——类型编码改走 ObjC runtime 的
    /// `class_getInstanceMethod`/`method_getTypeEncoding`（首字符即返回类型）。
    private static func injectedInt(_ target: IOBluetoothDevice, _ name: String) -> Int? {
        guard injectedFrameworkLoaded else { return nil }
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: target), selector),
              let typeEncoding = method_getTypeEncoding(method),
              let encoding = String(cString: typeEncoding).first,
              integerReturnEncodings.contains(encoding) else { return nil }
        typealias IntFn = @convention(c) (AnyObject, Selector) -> Int32
        let imp = target.method(for: selector)
        let fn = unsafeBitCast(imp, to: IntFn.self)
        return Int(fn(target, selector))
    }

    // MARK: - IOKit 注册表路径（苹果外设：Magic Mouse/Keyboard 等）

    /// 苹果外设电量：`AppleDeviceManagementHIDEventService` 节点的 `BatteryPercent*`（公开 IOKit API）。
    /// 返回：归一化地址 → 综合电量（多电池取最低；仅保留 1…100 的合法读数）。
    static func appleHIDBatteryPercents() -> [String: Int] {
        var result: [String: Int] = [:]
        guard let matchDict = IOServiceMatching("AppleDeviceManagementHIDEventService") else { return result }
        var iterator: io_iterator_t = 0
        // IOServiceGetMatchingServices 消费 matchDict 引用，无需再释放
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchDict, &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let props = registryProperties(of: service),
                  let address = hidDeviceAddress(props) else { continue }
            let resolved = BluetoothBatteryResolve.resolve(
                single: props["BatteryPercent"] as? Int,
                left: props["BatteryPercentLeft"] as? Int,
                right: props["BatteryPercentRight"] as? Int,
                casePercent: props["BatteryPercentCase"] as? Int)
            if let percent = resolved.percent {
                result[address] = percent
            }
        }
        return result
    }

    /// 节点的设备地址（归一化）：通常是 "aa-bb-…" 字符串，兼容 6 字节 Data 形式；
    /// 内置键盘/触控板等无地址节点返回 nil（不是蓝牙外设）。
    private static func hidDeviceAddress(_ props: [String: Any]) -> String? {
        if let text = props["DeviceAddress"] as? String, !text.isEmpty {
            return BatteryAlertNotification.normalizedDeviceID(text)
        }
        if let data = props["DeviceAddress"] as? Data, data.count == 6 {
            return data.map { String(format: "%02X", $0) }.joined(separator: "-")
        }
        return nil
    }

    private static func registryProperties(of service: io_object_t) -> [String: Any]? {
        var propertiesRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propertiesRef?.takeRetainedValue() as? [String: Any] else { return nil }
        return dict
    }
}
