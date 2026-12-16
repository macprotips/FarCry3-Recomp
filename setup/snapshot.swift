// Renders each screen of Setup.swift to a PNG, to check the design without running a build.
// swiftc -D SNAPSHOT -parse-as-library setup/Setup.swift setup/snapshot.swift -o snapshot && ./snapshot <folder>
import SwiftUI
import AppKit

@main
struct Snapshot {
    @MainActor static func main() {
        let folder = CommandLine.arguments[1]
        let installer = Installer.shared
        let game = URL(fileURLWithPath: "/Users/player/Library/Application Support/Steam/steamapps/common/Far Cry 3")
        let screens: [(String, () -> Void)] = [
            ("1-ready", { installer.game = game; installer.phase = .ready }),
            ("2-not-found", { installer.game = nil; installer.phase = .ready }),
            ("3-tools", { installer.phase = .needsTools }),
            ("4-working", { installer.game = game; installer.stageTitle = "Translating the game's code to C"; installer.progress = 0.42; installer.phase = .working }),
            ("5-done", { installer.phase = .done(app: URL(fileURLWithPath: "/Applications/FarCry3.app")) }),
            ("6-failed", { installer.phase = .failed("The files above aren't the Steam release this project is built for. In Steam: Far Cry 3 > Properties > Installed Files > Verify integrity of game files.") }),
        ]
        for (name, setUp) in screens {
            setUp()
            let view = NSHostingView(rootView: SetupView().environmentObject(installer))
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 440, height: 400), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
    }
}
