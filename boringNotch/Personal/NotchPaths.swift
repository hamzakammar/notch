//
//  NotchPaths.swift
//  boringNotch
//
//  Hooks and the app share one folder in the real home directory. A sandboxed
//  app's NSHomeDirectory() is the container, so this asks the account database.
//

import Darwin
import Foundation

enum NotchPaths {
    static let agentPortDefault = 17341
    static let focusHelperPort = 17342

    static var realHome: String {
        guard let password = getpwuid(getuid()), let directory = password.pointee.pw_dir else {
            return NSHomeDirectory()
        }
        return String(cString: directory)
    }

    static var supportDirectory: URL {
        URL(fileURLWithPath: realHome, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Notch", isDirectory: true)
    }

    static var agentsFile: URL {
        supportDirectory.appendingPathComponent("agents.json")
    }

    static var prayerCacheFile: URL {
        supportDirectory.appendingPathComponent("prayer-cache.json")
    }

    static var prayerSlotsFile: URL {
        supportDirectory.appendingPathComponent("prayer-slots.json")
    }

    static var hqCacheFile: URL {
        supportDirectory.appendingPathComponent("hq-today.json")
    }

    static var focusTokenFile: URL {
        supportDirectory.appendingPathComponent("focus-token")
    }

    static var agentHookScript: URL {
        supportDirectory.appendingPathComponent("notch-agent-hook.py")
    }

    static var focusHelperScript: URL {
        supportDirectory.appendingPathComponent("notch-focus-helper.py")
    }

    static func ensureSupportDirectory() {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
    }
}
