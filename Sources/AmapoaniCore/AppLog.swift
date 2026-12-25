import Foundation
import os

public enum AppLog {
    public static let subsystem = Bundle.main.bundleIdentifier ?? "local.ahampo.capsule"
    public static let shortcuts = Logger(subsystem: subsystem, category: "shortcuts")
    public static let microphone = Logger(subsystem: subsystem, category: "microphone")
    public static let capsule = Logger(subsystem: subsystem, category: "capsule")
}
