import AppKit

/// A UI scene the snapshot harness can render (`Ablage --snapshot <dir> [--scene <name>]`).
///
/// Each area registers its scenes in its own file `Snapshot/Scenes+<Area>.swift`
/// (`SnapshotRegistry.<area>Scenes`), so no shared list needs editing.
public struct SnapshotScene: Sendable {
    public var name: String
    /// Area of the scene: core, search, pinboards, preview, edit, settings, import.
    public var owner: String
    /// Size in points (rendered @2x).
    public var size: CGSize
    /// Builds the view to render. Use `SnapshotEnvironment` for fixture data.
    public var make: @MainActor @Sendable (SnapshotEnvironment) async throws -> NSView

    public init(
        name: String,
        owner: String,
        size: CGSize,
        make: @escaping @MainActor @Sendable (SnapshotEnvironment) async throws -> NSView
    ) {
        self.name = name
        self.owner = owner
        self.size = size
        self.make = make
    }
}

/// All registered scenes. Each `…Scenes` list lives in the file of its area.
public enum SnapshotRegistry {
    public static var all: [SnapshotScene] {
        coreScenes + searchScenes + pinboardsScenes + previewScenes + editScenes + settingsScenes + importScenes
    }

    public static func scene(named name: String) -> SnapshotScene? {
        all.first { $0.name == name }
    }
}
