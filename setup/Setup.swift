// Far Cry 3 Setup: finds the player's copy of the game, runs install.sh and shows its progress.
// Built by setup/make-setup.sh.
import SwiftUI
import AppKit

@main
struct SetupApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    var body: some Scene {
        Window("Far Cry 3 Setup", id: "setup") {
            SetupView().environmentObject(Installer.shared)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard Installer.shared.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop setting up Far Cry 3?"
        alert.informativeText = "The build will stop. Next time it starts over."
        alert.addButton(withTitle: "Keep Going")
        alert.addButton(withTitle: "Stop and Quit")
        if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        Installer.shared.stop()
        return .terminateNow
    }
}

// MARK: - Finding the game

enum Game {
    static let exe = "bin/farcry3.exe"

    // Looks in the default Steam library, then those listed in libraryfolders.vdf
    static func find() -> URL? {
        let steam = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam")
        var libraries = [steam.path]
        if let vdf = try? String(contentsOf: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), encoding: .utf8) {
            for line in vdf.split(separator: "\n") {
                let parts = line.split(separator: "\"")   // \t"path"\t\t"/Volumes/Games/SteamLibrary"
                if parts.count >= 4, parts[1] == "path" { libraries.append(String(parts[3])) }
            }
        }
        return libraries.lazy
            .map { URL(fileURLWithPath: $0).appendingPathComponent("steamapps/common/Far Cry 3") }
            .first(where: isGame)
    }

    // The install folder, given itself, its bin folder or farcry3.exe
    static func normalize(_ url: URL) -> URL? {
        var folder = url
        if folder.lastPathComponent.lowercased() == "farcry3.exe" { folder.deleteLastPathComponent() }
        if folder.lastPathComponent.lowercased() == "bin" { folder.deleteLastPathComponent() }
        return isGame(folder) ? folder : nil
    }

    static func isGame(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(exe).path)
    }
}

// MARK: - Running install.sh

@MainActor
final class Installer: ObservableObject {
    static let shared = Installer()

    enum Phase: Equatable { case ready, needsTools, working, done(app: URL), failed(String) }

    // install.sh's stages in order: share of the progress bar and usual duration
    private static let stages: [(weight: Double, seconds: Double)] = [
        (0.04, 40),     // Unpacking the source
        (0.01, 5),      // Checking requirements
        (0.02, 15),     // Verifying your copy of the game
        (0.08, 120),    // Preparing the tools
        (0.20, 300),    // Translating the game's code to C
        (0.63, 1100),   // Compiling and packaging
        (0.02, 15),     // Installing
    ]

    @Published var phase: Phase = .ready
    @Published var game: URL? = Game.find()
    @Published var stageTitle = ""
    @Published var progress = 0.0
    @Published var log: [String] = []
    @Published var skippedFixes = false

    private var pid: pid_t = 0
    private var stage = -1
    private var stageStart = Date()
    private var ticker: Timer?
    private var activity: NSObjectProtocol?
    private var lastError = ""
    private var toolsTimer: Timer?

    var isRunning: Bool { phase == .working }

    static var hasDeveloperTools: Bool {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        check.arguments = ["-p"]
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        guard (try? check.run()) != nil else { return false }
        check.waitUntilExit()
        return check.terminationStatus == 0
    }

    func start() {
        guard let game else { return }
        guard Self.hasDeveloperTools else { phase = .needsTools; return }
        let free = (try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? 0
        guard free > 10_000_000_000 else {
            phase = .failed("Setup needs about 10 GB of free space while it builds. Free up some space and try again.")
            return
        }
        guard let script = Bundle.main.path(forResource: "install", ofType: "sh") else { return }

        log = []
        lastError = ""
        skippedFixes = false
        stage = -1
        progress = 0
        stageTitle = "Starting"
        phase = .working
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Building Far Cry 3")
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in Installer.shared.tick() }
        }

        let logFile = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Far Cry 3 Setup.log")
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: logFile)

        let pipe = Pipe()
        pid = spawn(["/bin/bash", script, game.path], output: pipe.fileHandleForWriting.fileDescriptor)
        try? pipe.fileHandleForWriting.close()
        guard pid > 0 else { finish(status: 1); return }

        // read until everything the script started has closed the pipe, then collect its status
        let child = pid
        let output = pipe.fileHandleForReading
        Thread.detachNewThread {
            var pending = Data()
            while case let chunk = output.availableData, !chunk.isEmpty {
                logHandle?.write(chunk)
                pending.append(chunk)
                var lines: [String] = []
                while let newline = pending.firstIndex(of: 10) {
                    lines.append(String(decoding: pending[..<newline], as: UTF8.self))
                    pending.removeSubrange(...newline)
                }
                if !lines.isEmpty { DispatchQueue.main.async { Installer.shared.receive(lines) } }
            }
            try? logHandle?.close()
            var status: Int32 = 0
            waitpid(child, &status, 0)
            let last = String(decoding: pending, as: UTF8.self)
            DispatchQueue.main.async {
                Installer.shared.receive([last])
                Installer.shared.finish(status: status)
            }
        }
    }

    // In a process group of its own, so stop() reaches everything the script starts
    private func spawn(_ argv: [String], output: Int32) -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, output, 2)
        defer {
            posix_spawnattr_destroy(&attributes)
            posix_spawn_file_actions_destroy(&actions)
        }
        // apps start with a bare environment
        let environment = [
            "HOME=\(NSHomeDirectory())",
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin",
            "LANG=en_US.UTF-8",
            "TMPDIR=\(NSTemporaryDirectory())",
        ] + (ProcessInfo.processInfo.environment["FC3_INSTALL_DIR"].map { ["FC3_INSTALL_DIR=\($0)"] } ?? [])
        let cArgs = argv.map { strdup($0) } + [nil]
        let cEnv = environment.map { strdup($0) } + [nil]
        defer { (cArgs + cEnv).forEach { free($0) } }
        var child: pid_t = 0
        return posix_spawn(&child, argv[0], &actions, &attributes, cArgs, cEnv) == 0 ? child : 0
    }

    func stop() {
        if pid > 0 { kill(-pid, SIGTERM) }
    }

    private func receive(_ lines: [String]) {
        for line in lines where !line.isEmpty {
            log.append(line)
            if line.hasPrefix("==> ") {
                stage = min(stage + 1, Self.stages.count - 1)
                stageStart = Date()
                // "==> [4/5] Translating the game's code to C" -> "Translating the game's code to C"
                var title = line.dropFirst(4)
                if title.hasPrefix("["), let close = title.firstIndex(of: "]") {
                    title = title[title.index(after: close)...]
                }
                stageTitle = title.trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("error: ") {
                lastError = String(line.dropFirst(7))
            } else if line.hasPrefix("WARNING: patch") {
                skippedFixes = true
            }
        }
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    // Nothing reports progress within a stage: ease toward its end over its usual duration
    private func tick() {
        guard stage >= 0 else { return }
        let done = Self.stages[..<stage].reduce(0) { $0 + $1.weight }
        let (weight, seconds) = Self.stages[stage]
        let elapsed = Date().timeIntervalSince(stageStart)
        progress = done + weight * 0.95 * (1 - exp(-elapsed / seconds))
    }

    private func finish(status: Int32) {
        ticker?.invalidate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        pid = 0
        if status == 0, let installed = log.last(where: { $0.hasPrefix("Installed: ") }) {
            progress = 1
            phase = .done(app: URL(fileURLWithPath: String(installed.dropFirst(11))))
        } else {
            let message = lastError.isEmpty ? "The build stopped. Show Log has the details" : lastError
            phase = .failed(message.prefix(1).uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : "."))
        }
    }

    func installDeveloperTools() {
        let install = Process()
        install.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        install.arguments = ["--install"]
        try? install.run()
        // Apple's installer runs separately: wait for its tools to appear
        toolsTimer?.invalidate()
        toolsTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in Installer.shared.checkDeveloperTools() }
        }
    }

    private func checkDeveloperTools() {
        guard phase == .needsTools, Self.hasDeveloperTools else { return }
        toolsTimer?.invalidate()
        phase = .ready
    }

    static func showLog() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Far Cry 3 Setup.log"))
    }

    func chooseGame() {
        let panel = NSOpenPanel()
        panel.message = "Choose the Far Cry 3 folder (the one with bin and data_win32 in it), or farcry3.exe"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.directoryURL = game ?? FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let folder = Game.normalize(url) {
            game = folder
            if case .failed = phase { phase = .ready }
        } else {
            let alert = NSAlert()
            alert.messageText = "That isn't the Far Cry 3 folder"
            alert.informativeText = "Choose the folder with bin and data_win32 in it. In Steam: right-click Far Cry 3, then Manage > Browse local files."
            alert.runModal()
        }
    }
}

// MARK: - Window

struct SetupView: View {
    @EnvironmentObject var installer: Installer
    @State private var showLog = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Far Cry 3")
                    .font(.system(size: 34, weight: .bold))
                Text("for Mac")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 36)
            .padding(.bottom, 28)

            content
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 28)
        .frame(width: 440)
        .background(.regularMaterial)
        .animation(.default, value: installer.phase)
        .animation(.default, value: showLog)
    }

    @ViewBuilder private var content: some View {
        switch installer.phase {
        case .ready: ready
        case .needsTools: needsTools
        case .working: working
        case .done(let app): done(app)
        case .failed(let message): failed(message)
        }
    }

    private var ready: some View {
        VStack(spacing: 20) {
            GameFolderRow(game: installer.game) { installer.chooseGame() }
            Button { installer.start() } label: { Text("Install").frame(minWidth: 140) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(installer.game == nil)
            Text("Builds the Mac version from your copy of the game and adds it to Applications. It takes about 25 minutes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var needsTools: some View {
        VStack(spacing: 16) {
            Text("Setup needs Apple's Command Line Tools to build the game. They're free and install in a few minutes.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Install Command Line Tools") { installer.installDeveloperTools() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Text("Once they're installed, click Install again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(installer.stageTitle)
                .font(.headline)
            ProgressView(value: installer.progress)
            HStack {
                Text("You can keep using your Mac.")
                Spacer()
                Button(showLog ? "Hide Details" : "Details") { showLog.toggle() }
                    .buttonStyle(.link)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if showLog { LogView(lines: installer.log) }
        }
    }

    private func done(_ app: URL) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("Far Cry 3 is in your \(app.deletingLastPathComponent().lastPathComponent) folder.")
                .multilineTextAlignment(.center)
            if installer.skippedFixes {
                Text("Some of this port's fixes don't fit your copy of the game and were left out, so you may run into problems.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Log") { Installer.showLog() }
                    .buttonStyle(.link)
            }
            Button {
                NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, _ in
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            } label: { Text("Play").frame(minWidth: 140) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text(message)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("Show Log") { Installer.showLog() }
                    .controlSize(.large)
                Button("Try Again") { installer.start() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            GameFolderRow(game: installer.game) { installer.chooseGame() }
        }
    }
}

struct GameFolderRow: View {
    let game: URL?
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: game == nil ? "questionmark.folder" : "folder.fill")
                .font(.title2)
                .foregroundStyle(game == nil ? Color.secondary : Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(game == nil ? "Game not found" : "Your copy of Far Cry 3")
                    .font(.callout.weight(.medium))
                Text(game.map { ($0.path as NSString).abbreviatingWithTildeInPath }
                     ?? "Choose your Far Cry 3 folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(game == nil ? "Choose…" : "Change…", action: choose)
        }
        .padding(12)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                Text(lines.suffix(200).joined(separator: "\n"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                Color.clear.frame(height: 1).id("end")
            }
            .frame(height: 140)
            .padding(8)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .onChange(of: lines.count) { scroller.scrollTo("end") }
        }
    }
}
