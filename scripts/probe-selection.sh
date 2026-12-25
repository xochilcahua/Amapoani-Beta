#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/work/probe-selection"
mkdir -p "$build"
main="$build/probe-main.swift"
binary="$build/probe"
cat > "$main" <<'SWIFT'
import Foundation
import AppKit
import ApplicationServices
import Carbon
import Darwin

@main
struct ProbeSelection {
    static func shorten(_ text: String) -> String {
        let limit = 80
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…(\(text.count) characters)"
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> String {
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds)
        let attoseconds = Double(elapsed.components.attoseconds) / 1e18
        return String(format: "%.1f", (seconds + attoseconds) * 1000)
    }

    static func formatReading(_ reading: SelectionReading) -> String {
        switch reading {
        case .text(let text):
            return ".text(\(shorten(text)))"
        case .empty:
            return ".empty"
        case .permissionMissing:
            return ".permissionMissing"
        case .protectedField:
            return ".protectedField"
        case .unavailable:
            return ".unavailable"
        }
    }

    static func formatCapture(_ capture: DestinationCapture) -> String {
        switch capture {
        case .destination(let destination):
            let insertion = destination.insertion == .paste ? "paste" : "accessibility"
            return ".destination(insertion: \(insertion), range: \(destination.range.location)+\(destination.range.length), contents: \(shorten(destination.contents)))"
        case .none:
            return ".none"
        case .permissionMissing:
            return ".permissionMissing"
        case .protectedField:
            return ".protectedField"
        case .secureInput:
            return ".secureInput"
        case .unavailable:
            return ".unavailable"
        }
    }

    static func formatCheck(_ check: DestinationCheck) -> String {
        switch check {
        case .verified:
            return ".verified"
        case .focusChanged:
            return ".focusChanged"
        case .destinationChanged:
            return ".destinationChanged"
        case .none:
            return ".none"
        case .permissionMissing:
            return ".permissionMissing"
        case .protectedField:
            return ".protectedField"
        case .secureInput:
            return ".secureInput"
        case .unavailable:
            return ".unavailable"
        }
    }

    static func formatDelivery(_ result: DeliveryResult) -> String {
        switch result {
        case .delivered:
            return ".delivered"
        case .unverified:
            return ".unverified"
        case .failed(let failure):
            return ".failed(\(failure))"
        }
    }

    static func main() async {
        let arguments = CommandLine.arguments
        var deliverText: String?
        if arguments.count == 3, arguments[1] == "--deliver" {
            deliverText = arguments[2]
        } else if arguments.count != 1 {
            print("usage: probe-selection.sh [--deliver <text>]")
            exit(2)
        }
        for remaining in stride(from: 5, through: 1, by: -1) {
            print("countdown \(remaining)")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(1))
        }
        let accessibility = SystemAccessibilityTree()
        let applications = WorkspaceApplications()
        let pasteboard = SystemPasteboard()
        let clock = SystemDesktopClock()
        let secureInput = SystemSecureInput()
        let clipboard = ClipboardOwner(pasteboard: pasteboard, clock: clock)
        let reader = DesktopSelectionReader(
            accessibility: accessibility,
            applications: applications,
            clipboard: clipboard,
            secureInput: secureInput,
            clock: clock
        )
        let deliverer = DesktopDeliverer(
            accessibility: accessibility,
            applications: applications,
            clipboard: clipboard,
            secureInput: secureInput,
            clock: clock
        )
        let app = applications.frontmostApplication()
        print("frontmost \(app?.bundleIdentifier ?? "none") pid \(app?.processIdentifier ?? 0)")
        let readStart = ContinuousClock.now
        let reading = await reader.readSelection()
        print("selection \(formatReading(reading)) \(milliseconds(since: readStart)) ms")
        let captureStart = ContinuousClock.now
        let capture = await deliverer.captureDestination()
        print("destination \(formatCapture(capture)) \(milliseconds(since: captureStart)) ms")
        if case .destination(let destination) = capture {
            let checkStart = ContinuousClock.now
            let check = await deliverer.checkDestination(destination)
            print("destination-check \(formatCheck(check)) \(milliseconds(since: checkStart)) ms")
            if let deliverText {
                let deliveryStart = ContinuousClock.now
                let result = await deliverer.deliver(deliverText, to: destination)
                print("delivery \(formatDelivery(result)) \(milliseconds(since: deliveryStart)) ms")
            }
        }
    }
}
SWIFT
swiftc -O -parse-as-library -o "$binary" \
    "$root"/Sources/AmapoaniDesktop/*.swift "$main" \
    -framework AppKit -framework ApplicationServices -framework Carbon
exec "$binary" "$@"
