import Foundation
import IOKit

// MARK: - FunctionKeyMap
/// The keyboard driver lists USB keyboard usages paired with consumer or vendor usages.
/// Unknown slots stay usable as F keys, including on keyboards with a partial map.
nonisolated struct FunctionKeyMap: Equatable, Sendable {
    let controls: [Int: SystemControl]

    static let fallback = FunctionKeyMap(controls: [
        1: .brightnessDown, 2: .brightnessUp, 3: .missionControl, 4: .launchpad,
        7: .previousTrack, 8: .playPause, 9: .nextTrack,
        10: .mute, 11: .volumeDown, 12: .volumeUp,
    ])

    // MARK: - Connected Keyboard
    static func connected() -> Self {
        let property = "FnFunctionUsageMap"
        let match = [kIOPropertyExistsMatchKey: property] as CFDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS
        else { return .fallback }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            guard
                let map = IORegistryEntryCreateCFProperty(
                    service,
                    property as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeRetainedValue() as? String, let layout = Self(usageMap: map)
            else { continue }
            return layout
        }
        return .fallback
    }

    // MARK: - Usage Pairs
    init(controls: [Int: SystemControl]) {
        self.controls = controls
    }

    init?(usageMap: String) {
        let usages = usageMap.split(separator: ",", omittingEmptySubsequences: false).map {
            let item = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return item.hasPrefix("0x") ? UInt32(item.dropFirst(2), radix: 16) : UInt32(item)
        }
        var result: [Int: SystemControl] = [:]
        for index in stride(from: 0, to: usages.count - 1, by: 2) {
            guard let key = usages[index], (0x0007_003A...0x0007_0045).contains(key),
                let value = usages[index + 1], let control = Self.systemUsages[value]
            else { continue }
            result[Int(key - 0x0007_003A) + 1] = control
        }
        guard !result.isEmpty else { return nil }
        controls = result
    }

    private static let systemUsages: [UInt32: SystemControl] = [
        0xFF01_0021: .brightnessDown, 0xFF01_0020: .brightnessUp,
        0x00FF_0005: .brightnessDown, 0x00FF_0004: .brightnessUp,
        0x000C_0070: .brightnessDown, 0x000C_006F: .brightnessUp,
        0xFF01_0010: .missionControl, 0xFF01_0004: .launchpad,
        0x000C_0221: .spotlight, 0x000C_00CF: .dictation, 0x0001_009B: .doNotDisturb,
        0x00FF_0008: .illuminationUp, 0x00FF_0009: .illuminationDown,
        0x000C_00B4: .previousTrack, 0x000C_00CD: .playPause, 0x000C_00B3: .nextTrack,
        0x000C_00E2: .mute, 0x000C_00EA: .volumeDown, 0x000C_00E9: .volumeUp,
    ]
}
