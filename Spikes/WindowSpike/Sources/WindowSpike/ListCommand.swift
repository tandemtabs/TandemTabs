import CoreGraphics
import Foundation
import PrivateBridge
import SpikeKit
import WindowEngine

/// E1 (enumerate) + E2 (AX ↔ CGWindowID mapping, private vs public).
func runList() {
    let trusted = AccessibilityPermission.isTrusted
    print("AX trusted: \(trusted)   PrivateBridge: symbol=\(PrivateBridge.isSymbolLoaded) disabled=\(PrivateBridge.isDisabledByUser)")

    let allEntries = CGWindowList.entries(onScreenOnly: false)
    let onScreen = CGWindowList.entries(onScreenOnly: true)
    let onScreenIDs = Set(onScreen.map(\.windowID))

    let start = now()
    var appMs: [pid_t: Double] = [:]
    let apps = AXWindowInspector.regularApps().map { app in
        let t = now(); defer { appMs[app.pid] = ms(since: t) }
        return AXWindowInspector.snapshot(app: app)
    }
    let enumerateMs = ms(since: start)

    var axWindows = 0, standard = 0, withPrivate = 0
    var publicAgree = 0, publicDisagree = 0, publicAmbiguous = 0, publicNone = 0
    var privateNotInCG = 0
    var mappedPrivateIDs = Set<CGWindowID>()
    var disagreements: [String] = []

    for snap in apps {
        let header = "\n== \(snap.app.name) pid=\(snap.app.pid) \(snap.app.bundleIdentifier ?? "-")"
        if let error = snap.error {
            let cgCount = allEntries.filter { $0.ownerPID == snap.app.pid && $0.layer == 0 }.count
            print("\(header)  AX ERROR: \(error)   (CGWindowList layer-0 windows: \(cgCount))")
            continue
        }
        print("\(header)  windows=\(snap.windows.count)  snapshot=\(fmt(appMs[snap.app.pid] ?? 0)) ms")
        let publicMatches = CGWindowMatcher.matchAll(snap.windows.map { ($0.app.pid, $0.frame) }, in: allEntries)
        for (w, publicMatch) in zip(snap.windows, publicMatches) {
            axWindows += 1
            if w.isStandardWindow { standard += 1 }
            var flags: [String] = []
            if w.isMinimized { flags.append("minimized") }
            if w.isFullscreen { flags.append("fullscreen") }
            if w.isMain { flags.append("main") }
            if w.isFocused { flags.append("focused") }
            let publicText: String
            switch publicMatch {
            case .none: publicText = "none"
            case .unique(let id): publicText = "\(id)"
            case .ambiguous(let ids): publicText = "ambiguous\(ids)"
            }
            if let privateID = w.cgWindowID {
                withPrivate += 1
                mappedPrivateIDs.insert(privateID)
                if !allEntries.contains(where: { $0.windowID == privateID && $0.ownerPID == w.app.pid }) {
                    privateNotInCG += 1
                }
                switch publicMatch {
                case .unique(let id) where id == privateID: publicAgree += 1
                case .unique: publicDisagree += 1; disagreements.append("\(w.app.name)[\(w.index)] private=\(privateID) public=\(publicText)")
                case .ambiguous: publicAmbiguous += 1
                case .none: publicNone += 1; disagreements.append("\(w.app.name)[\(w.index)] private=\(privateID) public=none frame=\(fmt(w.frame))")
                }
            }
            let onScreenText = w.cgWindowID.map { onScreenIDs.contains($0) ? "on" : "off" } ?? "?"
            print("  [\(w.index)] \"\(w.title ?? "<nil>")\" \(fmt(w.frame)) \(w.role ?? "?")/\(w.subrole ?? "-") "
                + "\(flags.joined(separator: ",")) caps=\(describe(w.capabilities)) "
                + "cg private=\(w.cgWindowID.map(String.init) ?? "nil") public=\(publicText) screen=\(onScreenText)"
                + (w.errors.isEmpty ? "" : " errors=\(w.errors.map(\.description))"))
        }
    }

    // Windows CG sees on screen (layer 0, regular apps) that no AX window mapped to.
    let regularPIDs = Set(apps.map(\.app.pid))
    let unmatchedCG = onScreen.filter {
        $0.layer == 0 && regularPIDs.contains($0.ownerPID) && !mappedPrivateIDs.contains($0.windowID)
    }

    print("\n== Summary")
    print("apps=\(apps.count) (AX errors: \(apps.filter { $0.error != nil }.count))  AX windows=\(axWindows)  standard=\(standard)  enumerate=\(fmt(enumerateMs)) ms")
    print("E2 private: \(withPrivate)/\(axWindows) AX windows got a CGWindowID; \(privateNotInCG) of those not found in CGWindowList for the same pid")
    print("E2 public vs private (of \(withPrivate)): agree=\(publicAgree) disagree=\(publicDisagree) ambiguous=\(publicAmbiguous) none=\(publicNone)")
    if withPrivate > 0 {
        print("E2 public unique-correct rate: \(fmt(Double(publicAgree) / Double(withPrivate) * 100))%")
    }
    for line in disagreements { print("  mismatch: \(line)") }
    print("CG on-screen layer-0 windows of regular apps with no AX mapping: \(unmatchedCG.count)")
    for e in unmatchedCG {
        print("  cg=\(e.windowID) pid=\(e.ownerPID) \(e.ownerName ?? "?") \(fmt(e.bounds)) alpha=\(e.alpha)")
    }
}
