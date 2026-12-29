import AppKit
import IOKit.pwr_mgt

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }

    private var statusItem: NSStatusItem!
    private var displaySleepAssertion: IOPMAssertionID?
    private let restoreSleepKey = "RestoreSleepOverrideOnDisable"
    private var ownsSleepOverride: Bool {
        get { UserDefaults.standard.bool(forKey: restoreSleepKey) }
        set { UserDefaults.standard.set(newValue, forKey: restoreSleepKey) }
    }
    private var isChangingSleepSettings = false
    private var needsCleanup: Bool { ownsSleepOverride && displaySleepAssertion == nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: 46)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        if needsCleanup, (try? sleepIsDisabled()) == false {
            ownsSleepOverride = false
        }
        updateAppearance()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isChangingSleepSettings else { return .terminateCancel }
        return deactivate() ? .terminateNow : .terminateCancel
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard !isChangingSleepSettings else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else if displaySleepAssertion != nil || needsCleanup {
            deactivate()
        } else {
            activate()
        }
    }

    private func activate() {
        var assertionID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Insomnia is keeping the display awake" as CFString,
            &assertionID
        )

        guard result == kIOReturnSuccess else {
            showError("Could not keep the Mac awake", "macOS rejected the power assertion (error \(result)).")
            return
        }

        isChangingSleepSettings = true
        defer { isChangingSleepSettings = false }
        do {
            if try !sleepIsDisabled() {
                // Record recovery before changing the system-wide setting.
                ownsSleepOverride = true
                do {
                    try setSleepDisabled(true)
                } catch {
                    if isAuthorizationCancelled(error) || (try? sleepIsDisabled()) == false {
                        ownsSleepOverride = false
                    }
                    throw error
                }
            }
        } catch {
            IOPMAssertionRelease(assertionID)
            updateAppearance()
            if !isAuthorizationCancelled(error) {
                showError("Could not enable lid-closed wakefulness", error.localizedDescription)
            }
            return
        }
        displaySleepAssertion = assertionID
        updateAppearance()
    }

    @discardableResult
    private func deactivate() -> Bool {
        isChangingSleepSettings = true
        defer { isChangingSleepSettings = false }
        if ownsSleepOverride {
            do {
                if try sleepIsDisabled() { try setSleepDisabled(false) }
                ownsSleepOverride = false
            } catch {
                if !isAuthorizationCancelled(error) {
                    showError("Could not restore normal sleep", "\(error.localizedDescription) Try again, or run sudo pmset -a disablesleep 0 in Terminal.")
                }
                return false
            }
        }
        if let assertionID = displaySleepAssertion {
            IOPMAssertionRelease(assertionID)
            displaySleepAssertion = nil
        }
        updateAppearance()
        return true
    }

    private func sleepIsDisabled() throws -> Bool {
        let task = Process()
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-g"]
        task.standardOutput = output
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "Insomnia", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read macOS power settings."])
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.first == "SleepDisabled" else { continue }
            if fields.dropFirst().first == "1" { return true }
            if fields.dropFirst().first == "0" { return false }
            throw NSError(domain: "Insomnia", code: 2, userInfo: [NSLocalizedDescriptionKey: "macOS reported an unrecognized sleep override value."])
        }
        return false // pmset can omit SleepDisabled when no override has been set.
    }

    private func setSleepDisabled(_ disabled: Bool) throws {
        // Only these two fixed commands ever run with administrator privileges.
        let command = disabled ? "/usr/bin/pmset -a disablesleep 1" : "/usr/bin/pmset -a disablesleep 0"
        let script = NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")
        var failure: NSDictionary?
        guard script?.executeAndReturnError(&failure) != nil else {
            let code = failure?[NSAppleScript.errorNumber] as? Int ?? 1
            let message = failure?[NSAppleScript.errorMessage] as? String ?? "The administrator command failed."
            throw NSError(domain: "Insomnia.Authorization", code: code, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard try sleepIsDisabled() == disabled else {
            throw NSError(domain: "Insomnia", code: 3, userInfo: [NSLocalizedDescriptionKey: "macOS did not apply the requested sleep setting."])
        }
    }

    private func isAuthorizationCancelled(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "Insomnia.Authorization" && error.code == -128
    }

    private func showError(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private func updateAppearance() {
        guard let button = statusItem?.button else { return }
        let active = displaySleepAssertion != nil
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = switchImage(active: active, recovery: needsCleanup)
        if needsCleanup {
            button.toolTip = "Sleep override may still be active — click to restore normal sleep"
        } else {
            button.toolTip = active
                ? "Insomnia is on — stays awake with the lid closed. Click to turn off before packing your Mac."
                : "Insomnia is off — click to stay awake, even with the lid closed"
        }
        button.setAccessibilityLabel("Insomnia")
        button.setAccessibilityValue(needsCleanup ? "Restore sleep" : (active ? "On" : "Off"))
    }

    private func switchImage(active: Bool, recovery: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 38, height: 20), flipped: false) { _ in
            let track = NSRect(x: 1, y: 2, width: 36, height: 16)
            let trackPath = NSBezierPath(roundedRect: track, xRadius: 8, yRadius: 8)
            (recovery ? NSColor.systemOrange : (active ? NSColor.systemGreen : NSColor.secondaryLabelColor)).setFill()
            trackPath.fill()

            let knob = NSRect(x: active ? 21 : 3, y: 4, width: 12, height: 12)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: knob).fill()
            return true
        }
        image.isTemplate = false // Preserve green/gray rather than tinting the entire switch.
        return image
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let state = needsCleanup ? "Restore sleep" : (displaySleepAssertion == nil ? "Off" : "On")
        let stateItem = NSMenuItem(title: "Insomnia: \(state)", action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Insomnia", action: #selector(quit(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        if let button = statusItem.button {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
        }
    }

    @objc private func quit(_ sender: Any?) {
        NSApp.terminate(nil)
    }
}
