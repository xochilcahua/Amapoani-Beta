import AmapoaniDesktop
import Foundation
import Synchronization
import Testing

private let ownPair = KeyMapping(
    source: MicrophoneKey.microphoneKeySource,
    destination: MicrophoneKey.microphoneKeyDestination)
private let otherReal = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)
private let otherVirtual = KeyMapping(source: 0x7000000E2, destination: 0x7000000E3)

private final class TwoKeyboardHID: HIDUtility, Sendable {
    enum Device: Hashable { case real, virtual }

    private struct State {
        var mappings: [Device: [KeyMapping]]
        var log: [String] = []
        var ignoresSet = false
    }

    private let state: Mutex<State>

    init(real: [KeyMapping] = [], virtual: [KeyMapping] = [], ignoresSet: Bool = false) {
        state = Mutex(State(mappings: [.real: real, .virtual: virtual], ignoresSet: ignoresSet))
    }

    func mappings(_ device: Device) -> [KeyMapping] {
        state.withLock { $0.mappings[device] ?? [] }
    }

    var log: [String] {
        state.withLock { $0.log }
    }

    func run(_ arguments: [String]) throws -> String {
        guard let matchIndex = arguments.firstIndex(of: "--matching"),
              let data = arguments[matchIndex + 1].data(using: .utf8),
              let match = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HIDUtilityError.unavailable
        }
        let device: Device
        if match["Product"] as? String == "Apple Internal Keyboard / Trackpad", match["VendorID"] == nil {
            device = .real
        } else if match["VendorID"] as? Int == 1452, match["Product"] == nil {
            device = .virtual
        } else {
            throw HIDUtilityError.unavailable
        }
        let name = device == .real ? "real" : "virtual"
        if let index = arguments.firstIndex(of: "--set") {
            let body = try JSONSerialization.jsonObject(with: Data(arguments[index + 1].utf8))
            let entries = (body as? [String: Any])?["UserKeyMapping"] as? [[String: Any]] ?? []
            let parsed = entries.map { entry in
                KeyMapping(
                    source: (entry["HIDKeyboardModifierMappingSrc"] as! NSNumber).uint64Value,
                    destination: (entry["HIDKeyboardModifierMappingDst"] as! NSNumber).uint64Value)
            }
            state.withLock {
                $0.log.append("set \(name)")
                if !$0.ignoresSet { $0.mappings[device] = parsed }
            }
            return ""
        }
        let current = state.withLock {
            $0.log.append("get \(name)")
            return $0.mappings[device] ?? []
        }
        let header = "RegistryID Key Value\n100029139 UserKeyMapping "
        if current.isEmpty { return header + "(null)" }
        let blocks = current.map {
            "{ HIDKeyboardModifierMappingDst = \($0.destination); HIDKeyboardModifierMappingSrc = \($0.source); }"
        }
        return header + "(" + blocks.joined(separator: ",") + ")"
    }
}

private final class Suite {
    let name = "amapoani.tests.twokeyboards.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name)!
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
    }

    var owned: Bool {
        get { defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey) }
        set { defaults.set(newValue, forKey: MicrophoneKey.ownershipDefaultsKey) }
    }
}

@Test func enablingMapsTheRealKeyboardAndNotTheVirtualDevice() async {
    let suite = Suite()
    let hid = TwoKeyboardHID(real: [otherReal], virtual: [otherVirtual])
    let status = await MicrophoneKey(hid: hid, defaults: suite.defaults).configure(true)
    #expect(status == .active)
    #expect(hid.mappings(.real) == [otherReal, ownPair])
    #expect(hid.mappings(.virtual) == [otherVirtual])
    #expect(!hid.log.contains("set virtual"))
    #expect(suite.owned)
}

@Test func theKeyIsActiveOnlyAfterTheRealKeyboardReadsTheMappingBack() async {
    let suite = Suite()
    let working = TwoKeyboardHID()
    #expect(await MicrophoneKey(hid: working, defaults: suite.defaults).configure(true) == .active)
    let writes = working.log.filter { $0.hasSuffix("real") }
    #expect(writes.firstIndex(of: "set real").map { writes[$0...].contains("get real") } == true)

    let ignoringSuite = Suite()
    let ignoring = TwoKeyboardHID(ignoresSet: true)
    let key = MicrophoneKey(hid: ignoring, defaults: ignoringSuite.defaults)
    let status = await key.configure(true)
    guard case .problem = status else {
        Issue.record("A write that does not read back must not be active: \(status)")
        return
    }
    #expect(key.status == status)
}

@Test func theLeftoverPairOnTheVirtualDeviceIsRemovedOnlyWithTheOwnershipFlag() async {
    let flagged = Suite()
    flagged.owned = true
    let flaggedHID = TwoKeyboardHID(real: [otherReal], virtual: [otherVirtual, ownPair])
    #expect(await MicrophoneKey(hid: flaggedHID, defaults: flagged.defaults).configure(true) == .active)
    #expect(flaggedHID.mappings(.virtual) == [otherVirtual])
    #expect(flaggedHID.mappings(.real) == [otherReal, ownPair])

    let unflagged = Suite()
    let unflaggedHID = TwoKeyboardHID(real: [otherReal], virtual: [otherVirtual, ownPair])
    let key = MicrophoneKey(hid: unflaggedHID, defaults: unflagged.defaults)
    #expect(await key.configure(true) == .active)
    #expect(unflaggedHID.mappings(.virtual) == [otherVirtual, ownPair])
    #expect(await key.configure(false) == .off)
    #expect(unflaggedHID.mappings(.virtual) == [otherVirtual, ownPair])
    #expect(unflaggedHID.mappings(.real) == [otherReal])
}

@Test func anExistingOwnPairWithoutTheFlagIsActiveAndSurvivesQuit() async {
    let suite = Suite()
    let hid = TwoKeyboardHID(real: [otherReal, ownPair])
    let key = MicrophoneKey(hid: hid, defaults: suite.defaults)
    #expect(await key.configure(true) == .active)
    #expect(!suite.owned)
    key.releaseOnQuit()
    #expect(hid.mappings(.real) == [otherReal, ownPair])
    #expect(!hid.log.contains { $0.hasPrefix("set") })
}

@Test func quitReleasesTheRealKeyboard() async {
    let suite = Suite()
    let hid = TwoKeyboardHID(real: [otherReal], virtual: [otherVirtual])
    let key = MicrophoneKey(hid: hid, defaults: suite.defaults)
    #expect(await key.configure(true) == .active)
    key.releaseOnQuit()
    #expect(hid.mappings(.real) == [otherReal])
    #expect(hid.mappings(.virtual) == [otherVirtual])
    #expect(!suite.owned)
}

@Test func quitAfterAnUpgradeReleasesTheRealKeyboardAndTheLeftover() async {
    let suite = Suite()
    suite.owned = true
    let hid = TwoKeyboardHID(virtual: [ownPair])
    let key = MicrophoneKey(hid: hid, defaults: suite.defaults)
    #expect(await key.configure(true) == .active)
    key.releaseOnQuit()
    #expect(hid.mappings(.real).isEmpty)
    #expect(hid.mappings(.virtual).isEmpty)
}

@Test func quitReleasesTheRealKeyboardWhenBothDevicesHoldThePair() async {
    let suite = Suite()
    suite.owned = true
    let hid = TwoKeyboardHID(real: [ownPair], virtual: [ownPair])
    let key = MicrophoneKey(hid: hid, defaults: suite.defaults)
    #expect(await key.configure(true) == .active)
    key.releaseOnQuit()
    #expect(hid.mappings(.real).isEmpty)
    #expect(hid.mappings(.virtual).isEmpty)
}
