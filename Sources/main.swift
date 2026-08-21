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

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = batteryIcon(level: nil, charging: false)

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
            statusItem.button?.image = batteryIcon(level: nil, charging: false)
            return
        }

        statusItem.button?.image = batteryIcon(level: info.level, charging: info.charging)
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

    // MARK: - Menu bar icon

    /// Draws a horizontal battery glyph (nub on the right, like the shape
    /// of the battery itself) with the percentage rendered as text inside
    /// the body. Pass `level: nil` for the
    /// "unknown" state shown before the first reading comes back.
    func batteryIcon(level: Int?, charging: Bool) -> NSImage {
        let width: CGFloat = 28
        let height: CGFloat = 16

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let bodyRect = NSRect(x: 1, y: 2, width: width - 6, height: height - 4)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 3, yRadius: 3)
            NSColor.labelColor.setStroke()
            bodyPath.lineWidth = 1.3
            bodyPath.stroke()

            let nubRect = NSRect(x: bodyRect.maxX + 1.5, y: bodyRect.midY - 2.75, width: 2, height: 5.5)
            NSBezierPath(roundedRect: nubRect, xRadius: 1, yRadius: 1).fill()

            let clampedLevel = level.map { max(0, min(100, $0)) }
            if let clampedLevel {
                let innerRect = bodyRect.insetBy(dx: 2, dy: 2)
                let fillRect = NSRect(x: innerRect.minX, y: innerRect.minY,
                                      width: max(innerRect.width * CGFloat(clampedLevel) / 100.0,
                                                 clampedLevel > 0 ? 2 : 0),
                                      height: innerRect.height)
                let fillColor: NSColor
                if charging {
                    fillColor = .systemBlue
                } else if clampedLevel <= 20 {
                    fillColor = .systemRed
                } else if clampedLevel <= 50 {
                    fillColor = .systemYellow
                } else {
                    fillColor = .systemGreen
                }
                fillColor.setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: 1.5, yRadius: 1.5).fill()
            }

            let text = clampedLevel.map(String.init) ?? "--"
            let font = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white
            ]
            let attrString = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrString.size()
            let origin = NSPoint(x: bodyRect.midX - textSize.width / 2,
                                  y: bodyRect.midY - textSize.height / 2)
            attrString.draw(at: origin)

            return true
        }
        image.isTemplate = false
        return image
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
