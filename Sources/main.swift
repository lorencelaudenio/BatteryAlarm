import Cocoa
import IOKit.ps
import AVFoundation
import UserNotifications

/// Background app that watches battery percentage via IOKit's Power Sources
/// API and plays a looping alarm sound (+ a notification banner) whenever
/// the battery drops to or below `threshold` percent while unplugged.
///
/// It runs with no UI (no Dock icon, no menu bar item). Quit it from the
/// terminal with: killall BatteryAlarm
class AppDelegate: NSObject, NSApplicationDelegate {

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
        guard let info = getBatteryInfo() else { return }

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
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // background only — no Dock icon
app.run()
