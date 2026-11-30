import ApplicationServices
import Foundation
import SpikeKit
import WindowEngine

/// E3 (requested vs actual frame) + E10 (AXEnhancedUserInterface toggle).
/// `--restore` puts the original frame back after measuring.
func runFrame(pid: pid_t, index: Int, target: CGRect, euiOff: Bool, restore: Bool) throws {
    try requireTrust()
    let w = try window(pid: pid, index: index)
    let el = w.element
    let original = try el.frame()
    print("\(w.app.name)[\(index)] \"\(w.title ?? "")\" caps=\(describe(w.capabilities))")
    print("original  \(fmt(original))")
    print("requested \(fmt(target))")

    let appElement = AXElement.application(pid: pid)
    var euiRestoreValue: Bool?
    let euiBefore: Bool?
    do { euiBefore = try appElement.bool(AXAttributeName.enhancedUserInterface) } catch {
        euiBefore = nil
        print("AXEnhancedUserInterface read: \(error)")
    }
    print("AXEnhancedUserInterface before: \(euiBefore.map(String.init) ?? "nil (not set/unsupported)")")
    if euiOff, euiBefore == true {
        // Measured on macOS 15.7: the set returns kAXErrorNotImplemented but DOES apply,
        // so verify by reading back instead of trusting the error code.
        euiRestoreValue = true
        let reported = Result { try appElement.setBool(false, for: AXAttributeName.enhancedUserInterface) }
        let after = try? appElement.bool(AXAttributeName.enhancedUserInterface)
        print("AXEnhancedUserInterface -> false: set reported \(reported.errorText), read-back=\(after.map(String.init) ?? "nil")")
    }
    defer {
        if let value = euiRestoreValue {
            let reported = Result { try appElement.setBool(value, for: AXAttributeName.enhancedUserInterface) }
            let after = try? appElement.bool(AXAttributeName.enhancedUserInterface)
            print("AXEnhancedUserInterface restore -> \(value): set reported \(reported.errorText), read-back=\(after.map(String.init) ?? "nil")"
                + (after == value ? "" : "  RESTORE NOT CONFIRMED"))
        }
    }

    // Time each step of size → position → size separately.
    var stepTimes: [String] = []
    var t = now()
    do {
        try el.setSize(target.size, for: kAXSizeAttribute); stepTimes.append("size \(fmt(ms(since: t)))"); t = now()
        try el.setPoint(target.origin, for: kAXPositionAttribute); stepTimes.append("pos \(fmt(ms(since: t)))"); t = now()
        try el.setSize(target.size, for: kAXSizeAttribute); stepTimes.append("size \(fmt(ms(since: t)))")
    } catch {
        print("SET FAILED: \(error)")
    }
    print("set timings: \(stepTimes.joined(separator: ", ")) ms")

    let immediate = try? el.frame()
    print("actual (immediate)  \(fmt(immediate))")
    // Poll for up to 1 s to catch animated or deferred frame changes.
    let pollStart = now()
    var last = immediate
    var settledAt = 0.0
    while ms(since: pollStart) < 1000 {
        sleepMs(10)
        let current = try? el.frame()
        if current != last { last = current; settledAt = ms(since: pollStart) }
    }
    print("actual (after 1 s)  \(fmt(last))  last change at +\(fmt(settledAt)) ms")
    if let last, CGWindowMatcher.framesMatch(last, target) {
        print("RESULT: accepted")
    } else {
        print("RESULT: REJECTED/ADJUSTED (requested \(fmt(target)), actual \(fmt(last)))")
    }
    if immediate != last { print("NOTE: frame kept changing after the set returned (animation or async apply)") }

    if restore, let original {
        sleepMs(300)
        do { try el.setFrame(original) } catch { print("RESTORE FAILED: \(error)") }
        sleepMs(300)
        let back = try? el.frame()
        print("restored -> \(fmt(back))\(back.map { CGWindowMatcher.framesMatch($0, original) } == true ? "" : "  (MISMATCH vs original \(fmt(original)))")")
    }
}
