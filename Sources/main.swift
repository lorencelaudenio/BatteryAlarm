import Cocoa
import IOKit.ps
import AVFoundation
import UserNotifications

/// Menu-bar app that watches battery percentage via IOKit's Power Sources
/// API and plays a looping alarm sound (+ a notification banner) whenever
/// the battery drops to or below `threshold` percent while unplugged.
class AppDelegate: NSObject, NSApplicationDelegate {

    var statusItem: NSStatusItem!
    var statusMenuItem: NSMenuItem!
    var timer: Timer?
    var audioPlayer: AVAudioPlayer?
    var isAlarming = false
    var hasPlayedFullChargeSound = false

    // Low-battery threshold (0-100). Override without recompiling via:
    //   defaults write com.example.batteryalarm BatteryAlarmThreshold -int 15
    let threshold: Int = {
        let stored = UserDefaults.standard.integer(forKey: "BatteryAlarmThreshold")
        return stored > 0 ? stored : 20
    }()

    // How often to re-check the battery level, in seconds.
    let pollInterval: TimeInterval = 30.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        // The native macOS battery icon already shows the live percentage, so
        // instead of drawing our own battery glyph we use a single, unobtrusive
        // status item. It exists purely to keep the menu (Test/Stop Alarm, Quit)
        // reachable — full battery details live in its tooltip.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "⚡"
        statusItem.button?.toolTip = "BatteryAlarm"

        let menu = NSMenu()

        statusMenuItem = NSMenuItem(title: "Battery: --%", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        let thresholdItem = NSMenuItem(title: "Alarm threshold: \(threshold)%", action: nil, keyEquivalent: "")
        thresholdItem.isEnabled = false
        menu.addItem(thresholdItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Test Alarm", action: #selector(testAlarm), keyEquivalent: "t")
        menu.addItem(withTitle: "Stop Alarm", action: #selector(stopAlarmAction), keyEquivalent: "s")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")

        statusItem.menu = menu

        checkBattery()
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.checkBattery()
        }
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
        guard let info = getBatteryInfo() else {
            statusItem.button?.toolTip = "Battery: unknown"
            return
        }

        statusItem.button?.toolTip = "Battery: \(info.level)%\(info.charging ? " (Charging)" : "")"
        statusMenuItem.title = "Battery: \(info.level)%\(info.charging ? " (Charging)" : "")"

        if info.level >= 100 && info.charging {
            if !hasPlayedFullChargeSound {
                playFullChargeSound()
                hasPlayedFullChargeSound = true
            }
        } else {
            hasPlayedFullChargeSound = false
        }

        if info.level <= threshold && !info.charging {
            if !isAlarming {
                startAlarm(level: info.level)
            }
        } else if isAlarming {
            stopAlarmInternal()
        }
    }

    // MARK: - Alarm

    func startAlarm(level: Int) {
        isAlarming = true
        playLoopingSound()
        sendNotification(level: level)
    }

    @objc func testAlarm() {
        startAlarm(level: threshold)
    }

    @objc func stopAlarmAction() {
        stopAlarmInternal()
    }

    func stopAlarmInternal() {
        isAlarming = false
        audioPlayer?.stop()
        audioPlayer = nil
    }

    func playLoopingSound() {
        let soundPath = "/System/Library/Sounds/Sosumi.aiff"
        let url = URL(fileURLWithPath: soundPath)
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.numberOfLoops = -1
            audioPlayer?.volume = 1.0
            audioPlayer?.play()
        } catch {
            NSSound.beep()
        }
    }

    func playFullChargeSound() {
        let soundPath = "/System/Library/Sounds/Glass.aiff"
        let url = URL(fileURLWithPath: soundPath)
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.numberOfLoops = 0
            audioPlayer?.volume = 1.0
            audioPlayer?.play()
        } catch {
            NSSound.beep()
        }
    }

    func sendNotification(level: Int) {
        let content = UNMutableNotificationContent()
        content.title = "Low Battery"
        content.body = "Battery is at \(level)%. Please plug in your charger."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    @objc func quit() {
        NSApplication.shared.terminate(self)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu-bar only, no Dock icon
app.run()
