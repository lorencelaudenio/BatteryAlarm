import Cocoa
import IOKit.ps
import AVFoundation
import UserNotifications

let bundleID = "com.example.batteryalarm"
let showSettingsNote = Notification.Name("com.example.batteryalarm.showSettings")

/// Background app that watches battery percentage via IOKit's Power Sources
/// API and plays a looping alarm sound (+ a notification banner) whenever
/// the battery drops to or below the low threshold while unplugged, and a
/// single chime when it reaches the full-charge threshold while charging.
///
/// It runs with no UI (no Dock icon, no menu bar item). It is started
/// automatically at login by a LaunchAgent (with `--autostart`) and stays
/// hidden. When launched by hand (e.g. from Launchpad) it opens the Settings
/// window so you can view status and adjust thresholds/sounds.
class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    var timer: Timer?
    var audioPlayer: AVAudioPlayer?
    var isAlarming = false
    var hasPlayedFullChargeSound = false
    var isMonitoring = true

    // How often to re-check the battery level, in seconds.
    let pollInterval: TimeInterval = 30.0

    // Accessible built-in sound names (files in /System/Library/Sounds).
    let soundNames = ["Sosumi", "Glass", "Ping", "Pop", "Submarine", "Tink",
                      "Hero", "Bottle", "Frog", "Purr", "Basso", "Blow",
                      "Crystal", "Funk", "Morse", "Noir", "None"]

    let defaults = UserDefaults.standard

    // MARK: - Settings accessors

    func boolSetting(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }
    func intSetting(_ key: String, _ fallback: Int) -> Int {
        let v = defaults.object(forKey: key) as? Int ?? fallback
        return min(100, max(0, v))
    }
    func strSetting(_ key: String, _ fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    var lowEnabled: Bool { boolSetting("LowEnabled", true) }
    var lowThreshold: Int { intSetting("LowThreshold", 20) }
    var lowSound: String { strSetting("LowSound", "Sosumi") }

    var fullEnabled: Bool { boolSetting("FullEnabled", true) }
    var fullThreshold: Int { intSetting("FullThreshold", 100) }
    var fullSound: String { strSetting("FullSound", "Glass") }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let isAutoStart = CommandLine.arguments.contains("--autostart")

        // Single-instance handling. If another copy of this app is already
        // running, the new one either bows out (duplicate autostart) or asks
        // the existing one to show Settings, then exits cleanly so the
        // LaunchAgent's KeepAlive doesn't relaunch a duplicate.
        let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }

        if let existing = existing {
            if isAutoStart {
                NSApp.terminate(nil)   // duplicate watcher — just go away
            } else {
                DistributedNotificationCenter.default().post(name: showSettingsNote, object: bundleID)
                NSApp.terminate(nil)
            }
            return
        }

        // Listen so another instance can ask us to open Settings.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(receivedShowRequest),
            name: showSettingsNote, object: bundleID)

        if isAutoStart {
            startMonitoring() // hidden watcher, no window
        } else {
            startMonitoring() // become watcher AND show settings
            showSettings()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // keep running in the background
    }

    // MARK: - Monitoring

    @objc func receivedShowRequest(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.showSettings() }
    }

    func startMonitoring() {
        guard timer == nil else { return }
        isMonitoring = true
        refreshStatusUI()
        checkBattery()
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.checkBattery()
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        isMonitoring = false
        stopAlarmInternal()
        refreshStatusUI()
    }

    // MARK: - Battery reading

    func getBatteryInfo() -> (level: Int, charging: Bool)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        guard let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }

        for ps in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, ps)?
                .takeUnretainedValue() as? [String: AnyObject] else { continue }

            if let capacity = description[kIOPSCurrentCapacityKey as String] as? Int {
                let state = description[kIOPSPowerSourceStateKey as String] as? String
                let charging = (state == kIOPSACPowerValue)
                return (capacity, charging)
            }
        }
        return nil
    }

    @objc func checkBattery() {
        guard isMonitoring, let info = getBatteryInfo() else { return }

        // Full charge: fires once each time it reaches the threshold while
        // charging; resets when it drops below or unplugs.
        if fullEnabled && info.charging && info.level >= fullThreshold {
            if !hasPlayedFullChargeSound {
                playSound(named: fullSound, loop: false)
                if fullSound != "None" {
                    sendNotification(title: "Battery Full",
                                     body: "Battery is at \(info.level)%. You can unplug.")
                }
                hasPlayedFullChargeSound = true
            }
        } else if !info.charging || info.level < fullThreshold {
            hasPlayedFullChargeSound = false
        }

        // Low battery: loops while unplugged and at/below threshold.
        if lowEnabled && !info.charging && info.level <= lowThreshold {
            if !isAlarming {
                isAlarming = true
                playSound(named: lowSound, loop: true)
                if lowSound != "None" {
                    sendNotification(title: "Low Battery",
                                     body: "Battery is at \(info.level)%. Please plug in your charger.")
                }
            }
        } else if isAlarming {
            stopAlarmInternal()
        }
    }

    // MARK: - Alarm

    func stopAlarmInternal() {
        isAlarming = false
        audioPlayer?.stop()
        audioPlayer = nil
    }

    func playSound(named name: String, loop: Bool) {
        guard name != "None" else { return }
        do {
            audioPlayer?.stop()
            audioPlayer = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff"))
            audioPlayer?.numberOfLoops = loop ? -1 : 0
            audioPlayer?.volume = 1.0
            audioPlayer?.play()
        } catch {
            NSSound.beep()
        }
    }

    func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound]) // show banner even without focus
    }

    // MARK: - Settings window

    var window: NSWindow?
    var statusLabel: NSTextField!
    var monitorButton: NSButton!
    var lowEnabledBtn: NSButton!
    var lowThresholdLabel: NSTextField!
    var lowThresholdStepper: NSStepper!
    var lowSoundPopup: NSPopUpButton!
    var fullEnabledBtn: NSButton!
    var fullThresholdLabel: NSTextField!
    var fullThresholdStepper: NSStepper!
    var fullSoundPopup: NSPopUpButton!

    func showSettings() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let w = self.window {
                w.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                self.refreshUI()
                return
            }
            self.buildWindow()
            self.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
func buildWindow() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 0),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "BatteryAlarm Settings"
        win.isReleasedWhenClosed = false

        let titleLabel = NSTextField(labelWithString: "BatteryAlarm")
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 13)

        // ---- Low battery section ----
        let lowHeader = sectionHeader("🔻 Low Battery")

lowEnabledBtn = NSButton(checkboxWithTitle: "Enable low-battery alarm", target: self, action: #selector(lowToggled))
        lowEnabledBtn.state = lowEnabled ? .on : .off

        let lowThresholdRow = makeThresholdRow(title: "Alert below:", value: lowThreshold,
                                               onChanged: #selector(lowThresholdChanged))
        lowThresholdLabel = lowThresholdRow.label
        lowThresholdStepper = lowThresholdRow.stepper

        let lowSoundRow = makeSoundRow(title: "Sound:", value: lowSound, onChanged: #selector(lowSoundChanged))
        lowSoundPopup = lowSoundRow

        // ---- Full charge section ----
        let fullHeader = sectionHeader("🔋 Full Charge")
        fullEnabledBtn = NSButton(checkboxWithTitle: "Enable full-charge sound", target: self, action: #selector(fullToggled))
        fullEnabledBtn.state = fullEnabled ? .on : .off

        let fullThresholdRow = makeThresholdRow(title: "Chime when above:", value: fullThreshold,
                                                onChanged: #selector(fullThresholdChanged))
        fullThresholdLabel = fullThresholdRow.label
        fullThresholdStepper = fullThresholdRow.stepper

        let fullSoundRow = makeSoundRow(title: "Sound:", value: fullSound, onChanged: #selector(fullSoundChanged))
        fullSoundPopup = fullSoundRow
// ---- Actions ----
        monitorButton = NSButton(title: "Stop Monitoring", target: self, action: #selector(toggleMonitoring))
        monitorButton.bezelStyle = .rounded

        let killButton = NSButton(title: "Kill BatteryAlarm", target: self, action: #selector(killNow))
        killButton.bezelStyle = .rounded
        killButton.contentTintColor = .systemRed

        let hint = NSTextField(wrappingLabelWithString: "Monitoring continues while this window is closed. Open the app again to change settings.")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [
            titleLabel, statusLabel,
            lowHeader, lowEnabledBtn, lowThresholdRow.view, lowSoundRow,
            fullHeader, fullEnabledBtn, fullThresholdRow.view, fullSoundRow,
            NSStackView(views: [monitorButton, killButton]),
            hint
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

        let buttonRow = stack.arrangedSubviews[10] as! NSStackView
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10
        buttonRow.alignment = .centerY
        buttonRow.setHuggingPriority(.defaultLow, for: .horizontal)

        win.contentView = stack
        win.layoutIfNeeded()
        win.center()

        // Wrap stack so the window sizes to content.
        win.setContentSize(win.contentView!.fittingSize)

        window = win
        refreshUI()
    }
func sectionHeader(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return f
    }

    func makeThresholdRow(title: String, value: Int, onChanged: Selector) -> (view: NSView, label: NSTextField, stepper: NSStepper) {
        let label = NSTextField(labelWithString: "\(title) \(value)%")
        label.font = NSFont.systemFont(ofSize: 13)

        let stepper = NSStepper()
        stepper.minValue = 0
        stepper.maxValue = 100
        stepper.increment = 1
        stepper.integerValue = value
        stepper.target = self
        stepper.action = onChanged

        let view = NSStackView(views: [label, stepper])
        view.orientation = .horizontal
        view.spacing = 12
        view.alignment = .centerY

        label.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        return (view, label, stepper)
    }

    func makeSoundRow(title: String, value: String, onChanged: Selector) -> NSPopUpButton {
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 180, height: 25), pullsDown: false)
        pop.addItems(withTitles: soundNames)
        if let idx = soundNames.firstIndex(of: value) { pop.selectItem(at: idx) }
        pop.target = self
        pop.action = onChanged
        return pop
    }

    // MARK: - Actions (persist to defaults)

    @objc func lowToggled() {
        defaults.set(lowEnabledBtn.state == .on, forKey: "LowEnabled")
    }
    @objc func fullToggled() {
        defaults.set(fullEnabledBtn.state == .on, forKey: "FullEnabled")
    }
    @objc func lowThresholdChanged() {
        defaults.set(lowThresholdStepper.integerValue, forKey: "LowThreshold")
        lowThresholdLabel.stringValue = "Chime when at/below \(lowThresholdStepper.integerValue)%"
    }
    @objc func fullThresholdChanged() {
        defaults.set(fullThresholdStepper.integerValue, forKey: "FullThreshold")
        fullThresholdLabel.stringValue = "Chime when above \(fullThresholdStepper.integerValue)%"
    }
    @objc func lowSoundChanged() {
        defaults.set(soundNames[lowSoundPopup.indexOfSelectedItem], forKey: "LowSound")
    }
    @objc func fullSoundChanged() {
        defaults.set(soundNames[fullSoundPopup.indexOfSelectedItem], forKey: "FullSound")
    }

    @objc func toggleMonitoring() {
        if isMonitoring {
            stopMonitoring()
        } else {
            startMonitoring()
        }
    }

    @objc func killNow() {
        stopMonitoring()
        NSApp.terminate(nil) // clean exit (0) — KeepAlive won't relaunch
    }

    func refreshStatusUI() {
        guard let statusLabel = statusLabel, let monitorButton = monitorButton else { return }
        if isMonitoring {
            statusLabel.stringValue = "Status: ● Running"
            statusLabel.textColor = .systemGreen
            monitorButton.title = "Stop Monitoring"
        } else {
            statusLabel.stringValue = "Status: ○ Stopped"
            statusLabel.textColor = .systemGray
            monitorButton.title = "Start Monitoring"
        }
    }

    func refreshUI() {
        refreshStatusUI()
        lowEnabledBtn?.state = lowEnabled ? .on : .off
        lowThresholdStepper?.integerValue = lowThreshold
        lowThresholdLabel?.stringValue = "Chime when at/below \(lowThreshold)%"
        lowSoundPopup?.selectItem(withTitle: lowSound)
        fullEnabledBtn?.state = fullEnabled ? .on : .off
        fullThresholdStepper?.integerValue = fullThreshold
        fullThresholdLabel?.stringValue = "Chime when above \(fullThreshold)%"
        fullSoundPopup?.selectItem(withTitle: fullSound)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // background only — no Dock icon, no menu bar
app.run()