//
//  FocusModeService.swift
//  boringNotch
//
//  A focus timer, plus a root helper that blocks the chosen sites for the
//  whole Mac. The helper is the only thing that edits /etc/hosts or pf.
//  Quitting, ending focus, or the app dying (the helper watches our pid)
//  removes the block. A leftover mute is put back before the mixer starts.
//

import AppKit
import Darwin
import Defaults
import Foundation

enum FocusAdminResult {
    case success(String)
    case cancelled
    case failed(String)
}

enum FocusHelperSession {
    struct Reply {
        var ok: Bool
        var error: String?
        var missing: Bool
    }

    static func apply(domains: [String], pid: Int32) -> Reply {
        send(["cmd": "apply", "domains": domains, "pid": Int(pid)])
    }

    static func clear() -> Reply {
        send(["cmd": "clear"])
    }

    static func status() -> Reply {
        send(["cmd": "status"])
    }

    static func send(_ fields: [String: Any]) -> Reply {
        guard let token = readToken() else {
            return Reply(ok: false, error: "Focus helper is not installed.", missing: true)
        }
        var payload = fields
        payload["v"] = 1
        payload["token"] = token
        guard JSONSerialization.isValidJSONObject(payload),
              let body = try? JSONSerialization.data(withJSONObject: payload)
        else {
            return Reply(ok: false, error: "Couldn't build the focus request.", missing: false)
        }
        var packet = body
        packet.append(0x0A)
        switch exchange(packet) {
        case .failure(let message):
            let missing = message.contains("not running") || message.contains("not installed")
            return Reply(ok: false, error: message, missing: missing)
        case .success(let data):
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return Reply(ok: false, error: "The focus helper sent an unexpected reply.", missing: false)
            }
            if object["ok"] as? Bool == true {
                var notes: [String] = []
                if let warning = object["warning"] as? String, !warning.isEmpty {
                    notes.append(warning)
                }
                if let active = object["active"] as? Bool {
                    notes.append(active ? "A site block is active." : "No site block is active.")
                }
                return Reply(ok: true, error: notes.isEmpty ? nil : notes.joined(separator: " "), missing: false)
            }
            let error = object["error"] as? String ?? "The focus helper refused the request."
            return Reply(ok: false, error: error, missing: false)
        }
    }

    private static func readToken() -> String? {
        guard let data = try? Data(contentsOf: NotchPaths.focusTokenFile) else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// Not `Result`: its failure type has to be an `Error`, and these are status strings.
    private enum Exchange {
        case success(Data)
        case failure(String)
    }

    private static func exchange(_ packet: Data) -> Exchange {
        // Darwin. explicitly: this type's `send` method would otherwise hide Darwin.send.
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        if descriptor < 0 { return .failure("Couldn't open a local socket.") }
        defer { Darwin.close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(NotchPaths.focusHelperPort)).bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            return .failure("Couldn't use the local address.")
        }
        let flags = fcntl(descriptor, F_GETFL, 0)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        let connected: Int32 = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 && errno != EINPROGRESS {
            return .failure("Focus helper is not running.")
        }
        var waited = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        if poll(&waited, 1, 1500) <= 0 {
            return .failure("Focus helper is not running.")
        }
        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        let option = withUnsafeMutablePointer(to: &socketError) { errorPointer in
            withUnsafeMutablePointer(to: &length) { lengthPointer in
                getsockopt(descriptor, SOL_SOCKET, SO_ERROR, UnsafeMutableRawPointer(errorPointer), lengthPointer)
            }
        }
        if option != 0 || socketError != 0 {
            return .failure("Focus helper is not running.")
        }
        _ = fcntl(descriptor, F_SETFL, flags)
        let sent: Int = packet.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            return Darwin.send(descriptor, base, raw.count, 0)
        }
        if sent != packet.count {
            return .failure("The focus helper didn't take the request.")
        }
        var buffer = [UInt8](repeating: 0, count: 8192)
        let received = Darwin.recv(descriptor, &buffer, buffer.count, 0)
        if received <= 0 {
            return .failure("The focus helper closed the connection.")
        }
        let data = Data(buffer.prefix(received))
        if let newline = data.firstIndex(of: 0x0A) {
            return .success(Data(data.prefix(upTo: newline)))
        }
        return .success(data)
    }
}

@MainActor
final class FocusModeService: ObservableObject {
    static let shared = FocusModeService()

    @Published private(set) var active = false
    @Published private(set) var endsAt: Date?
    @Published private(set) var status = "Focus is off"
    @Published private(set) var busy = false

    private var timer: Timer?
    private var installTried = false

    private init() {}

    /// Puts mixer volumes back before the mixer reads them. Safe to call
    /// when the mixer has not started: it only writes Defaults.
    func recoverAfterLaunch() {
        restoreSnapshotIntoDefaults()
        active = false
        endsAt = nil
        Defaults[.focusSessionActive] = false
        DispatchQueue.global(qos: .utility).async {
            _ = FocusHelperSession.clear()
        }
    }

    func stopForQuit() {
        let shouldClear = active || Defaults[.focusSessionActive]
        active = false
        endsAt = nil
        timer?.invalidate()
        timer = nil
        restoreLiveMutes()
        Defaults[.focusSessionActive] = false
        guard shouldClear else { return }
        let waiter = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            _ = FocusHelperSession.clear()
            waiter.signal()
        }
        _ = waiter.wait(timeout: .now() + 2)
    }

    func toggle() {
        if active {
            end(announce: false)
        } else {
            begin()
        }
    }

    func begin() {
        begin(retryIfMissing: false)
    }

    private func begin(retryIfMissing: Bool) {
        guard Defaults[.focusModeEnabled], !busy, !active else { return }
        let domains = FocusRules.normalizedDomains(Defaults[.focusBlockedDomains])
        busy = true
        status = domains.isEmpty
            ? "Starting focus. No sites are listed, so nothing will be blocked."
            : "Blocking \(domains.count) sites…"
        let pid = ProcessInfo.processInfo.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            var reply = FocusHelperSession.apply(domains: domains, pid: pid)
            if retryIfMissing {
                var tries = 0
                while reply.missing && tries < 20 {
                    tries += 1
                    Thread.sleep(forTimeInterval: 0.25)
                    reply = FocusHelperSession.apply(domains: domains, pid: pid)
                }
            }
            Task { @MainActor in
                self.finishBegin(reply, domains: domains)
            }
        }
    }

    func end(announce: Bool) {
        guard active || Defaults[.focusSessionActive] else { return }
        active = false
        endsAt = nil
        timer?.invalidate()
        timer = nil
        Defaults[.focusSessionActive] = false
        restoreLiveMutes()
        status = "Removing the site block…"
        DispatchQueue.global(qos: .userInitiated).async {
            let reply = FocusHelperSession.clear()
            Task { @MainActor in
                if reply.ok {
                    self.status = "Focus is off. Sites are unblocked."
                    if announce {
                        PersonalNotifier.notify(id: "focus-ended", title: "Focus ended", body: "Sites are unblocked.")
                    }
                } else if reply.missing {
                    self.status = "Focus is off. The helper was not running, so there was nothing to remove."
                } else {
                    self.status = reply.error ?? "Focus ended, but the site block might still be on."
                    PersonalNotifier.notify(
                        id: "focus-ended",
                        title: "Focus ended",
                        body: "The site block might still be on. Open Notch and end focus again."
                    )
                }
            }
        }
    }

    func installHelper() -> String {
        if let blocked = sandboxRefusal() {
            return blocked
        }
        guard let script = preparedHelperScript() else {
            return "The focus helper is missing from the Notch app. From the repo, run: python3 boringNotch/Personal/notch-focus-helper.py status"
        }
        let command = "/usr/bin/python3 \(shellQuote(script.path)) install --user \(shellQuote(NSUserName()))"
        switch runAdmin(command) {
        case .success(let output):
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Focus helper installed." : trimmed
        case .cancelled:
            return "Password prompt cancelled. Nothing was blocked."
        case .failed(let message):
            return "\(message)\nIf the password dialog did not appear, run this in Terminal:\n\(terminalInstallCommand(script))"
        }
    }

    /// What Settings and the Today tab show for "Check focus helper".
    func helperReport() -> String {
        if let blocked = sandboxRefusal() {
            return blocked
        }
        guard let script = preparedHelperScript() else {
            return "The focus helper is missing from the Notch app. From the repo: python3 boringNotch/Personal/notch-focus-helper.py status"
        }
        let statusCommand = "python3 \(shellQuote(script.path)) status"
        let reply = FocusHelperSession.status()
        if reply.ok {
            let detail = (reply.error?.isEmpty == false) ? reply.error! : "Helper is running."
            return "\(detail)\nTerminal:\n\(statusCommand)"
        }
        if reply.missing {
            return "Helper is not running, so focus cannot block sites yet.\nInstall from here, or in Terminal:\n\(terminalInstallCommand(script))\nThen:\n\(statusCommand)"
        }
        return "\(reply.error ?? "Helper check failed.")\nTerminal:\n\(statusCommand)"
    }

    func removeHelper() -> String {
        if let blocked = sandboxRefusal() {
            return blocked
        }
        guard let script = preparedHelperScript() else {
            return "Copy boringNotch/Personal/notch-focus-helper.py into \(NotchPaths.supportDirectory.path) and try again."
        }
        if active {
            end(announce: false)
        }
        let command = "/usr/bin/python3 \(shellQuote(script.path)) uninstall"
        switch runAdmin(command) {
        case .success:
            return "Focus helper removed, and any site block it owned was cleared."
        case .cancelled:
            return "Password prompt cancelled. The helper is still installed."
        case .failed(let message):
            return message
        }
    }

    private func finishBegin(_ reply: FocusHelperSession.Reply, domains: [String]) {
        busy = false
        if reply.ok {
            installTried = false
            muteIfNeeded()
            let minutes = max(1, Defaults[.focusMinutes])
            endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
            active = true
            Defaults[.focusSessionActive] = true
            if let warning = reply.error, !warning.isEmpty {
                status = "Focus is on. \(warning)"
            } else {
                status = domains.isEmpty ? "Focus is on." : "Focus is on. \(domains.count) sites blocked."
            }
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.tick()
                }
            }
            return
        }
        if reply.missing, !installTried {
            installTried = true
            if let blocked = sandboxRefusal() {
                status = blocked
                return
            }
            status = "macOS will ask for your password to install the focus blocker. It edits /etc/hosts and a pf anchor, and removes both when focus ends."
            let message = installHelper()
            if message.hasPrefix("Password prompt cancelled") || message.hasPrefix("Copy boringNotch/") {
                status = message
                return
            }
            if FocusHelperSession.readTokenForUI() == nil {
                status = message
                return
            }
            begin(retryIfMissing: true)
            return
        }
        status = reply.error ?? "Couldn't start the site block."
    }

    private func tick() {
        guard let endsAt, Date() >= endsAt else { return }
        end(announce: true)
    }

    private func muteIfNeeded() {
        guard Defaults[.focusMuteApps] else { return }
        let ids = Defaults[.focusMuteBundleIDs]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !ids.isEmpty else { return }
        var snapshot: [String: MixerSetting] = [:]
        for id in ids {
            let current = MixerModel.shared.setting(for: id)
            snapshot[id] = current
            var muted = current
            muted.muted = true
            MixerModel.shared.applySetting(muted, for: id)
        }
        Defaults[.focusMuteSnapshot] = snapshot
        Defaults[.focusMuteSnapshotSaved] = true
    }

    private func restoreLiveMutes() {
        guard Defaults[.focusMuteSnapshotSaved] else { return }
        let snapshot = Defaults[.focusMuteSnapshot]
        for (id, setting) in snapshot {
            MixerModel.shared.applySetting(setting, for: id)
        }
        Defaults[.focusMuteSnapshot] = [:]
        Defaults[.focusMuteSnapshotSaved] = false
    }

    private func restoreSnapshotIntoDefaults() {
        guard Defaults[.focusMuteSnapshotSaved] else { return }
        var settings = Defaults[.mixerSettings]
        for (id, setting) in Defaults[.focusMuteSnapshot] {
            if setting.needsTap {
                settings[id] = setting
            } else {
                settings.removeValue(forKey: id)
            }
        }
        Defaults[.mixerSettings] = settings
        Defaults[.focusMuteSnapshot] = [:]
        Defaults[.focusMuteSnapshotSaved] = false
    }

    /// Copies the bundled helper into Application Support so Terminal can run
    /// the same file if the sandboxed password dialog is refused.
    private func preparedHelperScript() -> URL? {
        NotchPaths.ensureSupportDirectory()
        if let bundled = Bundle.main.url(forResource: "notch-focus-helper", withExtension: "py")
            ?? Bundle.main.url(forResource: "notch-focus-helper", withExtension: "py", subdirectory: "Personal") {
            try? FileManager.default.removeItem(at: NotchPaths.focusHelperScript)
            try? FileManager.default.copyItem(at: bundled, to: NotchPaths.focusHelperScript)
        }
        let path = NotchPaths.focusHelperScript.path
        return FileManager.default.isReadableFile(atPath: path) ? NotchPaths.focusHelperScript : nil
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func terminalInstallCommand(_ script: URL) -> String {
        "sudo /usr/bin/python3 \(shellQuote(script.path)) install --user \(shellQuote(NSUserName()))"
    }

    /// App Sandbox sets this. `do shell script … with administrator privileges` cannot run there.
    private func sandboxRefusal() -> String? {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else { return nil }
        return "Notch is still sandboxed, so macOS will not show the administrator password dialog and focus cannot install its helper. Quit this copy and run a build of this version, which turns the sandbox off."
    }

    private func runAdmin(_ command: String) -> FocusAdminResult {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return .failed("Couldn't build the administrator prompt.")
        }
        let output = script.executeAndReturnError(&error)
        if let error {
            let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if number == -128 {
                return .cancelled
            }
            let message = error[NSAppleScript.errorMessage] as? String ?? "The administrator command failed."
            let suffix = number.map { " (AppleScript \($0))" } ?? ""
            return .failed(message + suffix)
        }
        return .success(output.stringValue ?? "")
    }
}

extension FocusHelperSession {
    /// Used after install to see if the token file appeared. The token itself stays out of the UI.
    static func readTokenForUI() -> String? {
        guard let data = try? Data(contentsOf: NotchPaths.focusTokenFile) else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : "saved"
    }
}
