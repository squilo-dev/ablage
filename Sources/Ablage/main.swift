import AblageUI
import AppKit
import Foundation

// Entry point: menu bar app, or one of the command line modes (SPEC §2).
switch LaunchMode.parse(CommandLine.arguments) {
case .app:
    AppDelegate.runApp()
case .help:
    print(LaunchMode.usage)
case .invalid(let message):
    FileHandle.standardError.write(Data("\(message)\n\n\(LaunchMode.usage)\n".utf8))
    exit(2)
case .listScenes:
    exit(CommandLineRunner.listScenes())
case .snapshot(let directory, let scene, let appearances):
    // Offscreen rendering only: no Dock icon, no status item, no windows on screen.
    NSApplication.shared.setActivationPolicy(.prohibited)
    Task { @MainActor in
        exit(await SnapshotRunner.run(directory: directory, sceneName: scene, appearances: appearances))
    }
    RunLoop.main.run()
case .importPaste(let path, let dryRun):
    Task { @MainActor in
        exit(await CommandLineRunner.importPaste(path: path, dryRun: dryRun))
    }
    RunLoop.main.run()
}
