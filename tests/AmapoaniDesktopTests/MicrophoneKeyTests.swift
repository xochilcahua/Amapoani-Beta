import Testing
import Foundation
import AmapoaniDesktop

private let ownMapping = KeyMapping(
    source: MicrophoneKey.microphoneKeySource,
    destination: MicrophoneKey.microphoneKeyDestination
)

private let hidHeader = "RegistryID Key Value\n"
private let hidRow = "100029139 UserKeyMapping "
private let ownPairText = "{ HIDKeyboardModifierMappingDst = 30064771176; HIDKeyboardModifierMappingSrc = 51539607759; }"

private func makeDefaults() -> (UserDefaults, String) {
    let suite = "amapoani.t1-2.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (defaults, suite)
}

private func hidutilMultiOutput(_ mappings: [KeyMapping], registryID: String = "100029139") -> String {
    if mappings.isEmpty {
        return hidHeader + "\(registryID) UserKeyMapping (null)"
    }
    var lines = [hidHeader + "\(registryID) UserKeyMapping ("]
    for (index, mapping) in mappings.enumerated() {
        let comma = index == mappings.count - 1 ? "" : ","
        lines.append("    {")
        lines.append("        HIDKeyboardModifierMappingDst = \(mapping.destination);")
        lines.append("        HIDKeyboardModifierMappingSrc = \(mapping.source);")
        lines.append("    }\(comma)")
    }
    lines.append(")")
    return lines.joined(separator: "\n")
}

@Test func parseClassifiesUserKeyMappingOutput() {
    let cases: [(String, MicrophoneKey.Mapping)] = [
        (hidHeader + hidRow + "(null)", .empty),
        (hidHeader + hidRow + "(\n)\n", .empty),
        (hidHeader + hidRow + "(\n" + ownPairText + "\n)", .ownPair),
        (hidHeader + hidRow + "(" + ownPairText
            + ", { HIDKeyboardModifierMappingDst = 123; HIDKeyboardModifierMappingSrc = 456; })", .other),
        (hidHeader + hidRow + "()", .empty),
        (hidHeader + hidRow + "()\n123456 UserKeyMapping ()", .unavailable),
        (hidHeader, .unavailable),
        ("unrecognized", .unavailable)
    ]
    for (output, expected) in cases {
        #expect(MicrophoneKey.parse(output) == expected)
    }
}

@Test func mappingsParseEmptySingleAndSeveralPairs() {
    #expect(MicrophoneKey.mappings(from: hidHeader + hidRow + "(null)") == [])
    #expect(MicrophoneKey.mappings(from: hidHeader + hidRow + "(\n" + ownPairText + "\n)") == [ownMapping])
    let other = KeyMapping(source: 456, destination: 123)
    let multi = MicrophoneKey.mappings(from: hidutilMultiOutput([ownMapping, other]))
    #expect(multi?.count == 2)
    #expect(multi?.contains(ownMapping) == true)
    #expect(multi?.contains(other) == true)
    #expect(MicrophoneKey.mappings(from: hidHeader) == nil)
    #expect(MicrophoneKey.mappings(from: hidHeader + hidRow + "()\n123456 UserKeyMapping ()") == nil)
    #expect(MicrophoneKey.mappings(from: "not hidutil output") == nil)
}

@Test func mergedMappingsKeepsExistingAndEditsOnlyOwnPair() {
    let other1 = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)
    let other2 = KeyMapping(source: 0x7000000E2, destination: 0x7000000E3)
    let lookalike = KeyMapping(source: MicrophoneKey.microphoneKeySource, destination: 0x7000000E4)
    let added = MicrophoneKey.mergedMappings([other1, other2], addingOwnPair: true)
    #expect(added?.count == 3)
    #expect(added?.contains(other1) == true)
    #expect(added?.contains(other2) == true)
    #expect(added?.contains(ownMapping) == true)
    let idempotent = MicrophoneKey.mergedMappings([other1, ownMapping], addingOwnPair: true)
    #expect(idempotent?.count == 2)
    #expect(idempotent?.filter { $0 == ownMapping }.count == 1)
    #expect(idempotent?.contains(other1) == true)
    let emptyAdded = MicrophoneKey.mergedMappings([], addingOwnPair: true)
    #expect(emptyAdded == [ownMapping])
    let removed = MicrophoneKey.mergedMappings([other1, ownMapping, lookalike], addingOwnPair: false)
    #expect(removed?.count == 2)
    #expect(removed?.contains(other1) == true)
    #expect(removed?.contains(lookalike) == true)
    #expect(removed?.contains(ownMapping) == false)
    let onlyOwn = MicrophoneKey.mergedMappings([ownMapping], addingOwnPair: false)
    #expect(onlyOwn == [])
}

@Test func jsonEncodingPreservesMappings() {
    let other = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)
    let mappings = [other, ownMapping]
    let json = MicrophoneKey.json(for: mappings)
    #expect(FakeHIDUtility.parseJSONMappings(json) == mappings)
    #expect(FakeHIDUtility.parseJSONMappings(MicrophoneKey.json(for: [])) == [])
}

@Test func configureEnablesOwnPairOnTheBuiltInKeyboard() async {
    let keyboards = [("100029139", "first"), ("200040000", "second")]
    for (registryID, _) in keyboards {
        let (defaults, suite) = makeDefaults()
        let hid = FakeHIDUtility(mappings: [], registryID: registryID, requiredProduct: MicrophoneKeyboard.product)
        let key = MicrophoneKey(hid: hid, defaults: defaults)
        let status = await key.configure(true)
        #expect(status == .active)
        #expect(key.status == .active)
        #expect(defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
        #expect(hid.currentMappings() == [ownMapping])
        let calls = hid.recordedCalls()
        #expect(!calls.isEmpty)
        for call in calls {
            #expect(call[0] == "property")
            let matchIndex = call.firstIndex(of: "--matching")
            #expect(matchIndex != nil)
            if let matchIndex {
                #expect(call[matchIndex + 1] == MicrophoneKey.matchingProperties)
            }
        }
        defaults.removePersistentDomain(forName: suite)
    }
}

@Test func matchingPropertiesTargetTheBuiltInKeyboardOnly() async {
    guard let data = MicrophoneKey.matchingProperties.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let dictionary = object as? [String: Any] else {
        Issue.record("matchingProperties is not a JSON object")
        return
    }
    #expect(dictionary["Product"] as? String == MicrophoneKeyboard.product)
    #expect((dictionary["PrimaryUsagePage"] as? NSNumber)?.uint64Value == 1)
    #expect((dictionary["PrimaryUsage"] as? NSNumber)?.uint64Value == 6)
    #expect(dictionary["VendorID"] == nil)

    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let hid = FakeHIDUtility(mappings: [], requiredProduct: "Other Keyboard")
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let status = await key.configure(true)
    guard case .problem = status else {
        Issue.record("Expected a problem when the built-in keyboard is missing, got \(status)")
        return
    }
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(hid.currentMappings().isEmpty)
    #expect(!hid.recordedCalls().isEmpty)
}

@Test func configureAddsOwnPairWhileKeepingExistingMappings() async {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)
    let hid = FakeHIDUtility(mappings: [other], requiredProduct: MicrophoneKeyboard.product)
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let status = await key.configure(true)
    #expect(status == .active)
    let final = hid.currentMappings()
    #expect(final.count == 2)
    #expect(final.contains(other))
    #expect(final.contains(ownMapping))
    #expect(defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
}

@Test func configureRemovesOnlyOwnPairAndKeepsExistingMappings() async {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)
    let lookalike = KeyMapping(source: MicrophoneKey.microphoneKeySource, destination: 0x7000000E4)
    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let hid = FakeHIDUtility(mappings: [other, ownMapping, lookalike], requiredProduct: MicrophoneKeyboard.product)
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let status = await key.configure(false)
    #expect(status == .off)
    let final = hid.currentMappings()
    #expect(final.count == 2)
    #expect(final.contains(other))
    #expect(final.contains(lookalike))
    #expect(!final.contains(ownMapping))
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
}

@Test func releaseOnQuitWaitsAtMostFiveHundredMillisecondsWhenHIDUtilityHangs() {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let hid = FakeHIDUtility(mappings: [ownMapping], requiredProduct: MicrophoneKeyboard.product)
    hid.enableHang()
    let key = MicrophoneKey(hid: hid, defaults: defaults)
    let start = ContinuousClock.now
    key.releaseOnQuit()
    let elapsed = ContinuousClock.now - start
    hid.releaseHang()
    #expect(elapsed <= .milliseconds(650))
    #expect(!hid.recordedCalls().isEmpty)
}

@Test func releaseOnQuitWhileConfigureIsReadingPreventsSetAndDoubleQuitDoesNotDoubleWait() async {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let hid = FakeHIDUtility(mappings: [], requiredProduct: MicrophoneKeyboard.product)
    hid.enableHang()
    let key = MicrophoneKey(hid: hid, defaults: defaults)

    let configTask = Task {
        await key.configure(true)
    }
    while hid.recordedCalls().isEmpty {
        await Task.yield()
    }

    let start = ContinuousClock.now
    key.releaseOnQuit()
    key.releaseOnQuit()
    let elapsed = ContinuousClock.now - start

    hid.releaseHang()
    let finalStatus = await configTask.value

    #expect(elapsed <= .milliseconds(650))
    #expect(finalStatus == .off)
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(hid.currentMappings().isEmpty)
    #expect(!hid.recordedCalls().contains { $0.contains("--set") })
}

@Test func configureAfterReleaseOnQuitDoesNothing() async {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let hid = FakeHIDUtility(mappings: [], requiredProduct: MicrophoneKeyboard.product)
    let key = MicrophoneKey(hid: hid, defaults: defaults)

    key.releaseOnQuit()
    let status = await key.configure(true)

    #expect(status == .off)
    #expect(hid.recordedCalls().isEmpty)
    #expect(!defaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
}

@Test func concurrentSecondReleaseOnQuitSharesFirstDeadlineAndDoesNotReturnEarly() async {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let hid = FakeHIDUtility(mappings: [ownMapping], requiredProduct: MicrophoneKeyboard.product)
    hid.enableHang()
    let key = MicrophoneKey(hid: hid, defaults: defaults)

    let first = Task.detached {
        let start = ContinuousClock.now
        key.releaseOnQuit()
        return ContinuousClock.now - start
    }
    while hid.recordedCalls().isEmpty {
        await Task.yield()
    }
    let second = Task.detached {
        let start = ContinuousClock.now
        key.releaseOnQuit()
        return ContinuousClock.now - start
    }

    let firstElapsed = await first.value
    let secondElapsed = await second.value
    hid.releaseHang()

    #expect(firstElapsed <= .milliseconds(650))
    #expect(secondElapsed <= .milliseconds(650))
    #expect(secondElapsed >= .milliseconds(300))
}

@Test func nextLaunchRepairsStaleOwnershipMappingWhenDisabledOrTakesItOverWhenEnabled() async {
    let other = KeyMapping(source: 0x7000000E0, destination: 0x7000000E1)

    let (offDefaults, offSuite) = makeDefaults()
    defer { offDefaults.removePersistentDomain(forName: offSuite) }
    offDefaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let offHID = FakeHIDUtility(mappings: [other, ownMapping], requiredProduct: MicrophoneKeyboard.product)
    let offKey = MicrophoneKey(hid: offHID, defaults: offDefaults)
    let offStatus = await offKey.configure(false)
    #expect(offStatus == .off)
    #expect(!offDefaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(offHID.currentMappings() == [other])

    let (onDefaults, onSuite) = makeDefaults()
    defer { onDefaults.removePersistentDomain(forName: onSuite) }
    onDefaults.set(true, forKey: MicrophoneKey.ownershipDefaultsKey)
    let onHID = FakeHIDUtility(mappings: [other, ownMapping], requiredProduct: MicrophoneKeyboard.product)
    let onKey = MicrophoneKey(hid: onHID, defaults: onDefaults)
    let onStatus = await onKey.configure(true)
    #expect(onStatus == .active)
    #expect(onDefaults.bool(forKey: MicrophoneKey.ownershipDefaultsKey))
    #expect(onHID.currentMappings().contains(ownMapping))
    #expect(onHID.currentMappings().contains(other))
}
