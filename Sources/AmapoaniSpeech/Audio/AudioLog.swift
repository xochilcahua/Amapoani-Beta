import Foundation
import os

enum AudioLog {
    static let microphone = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "local.ahampo.capsule",
        category: "microphone")
}
