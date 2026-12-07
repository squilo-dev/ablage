import Foundation

/// Classifies and prepares one Paste item for `ItemStore.insert`. Runs off the main actor.
///
/// Ablage's classifier decides the kind, with three exceptions that keep what the user saw in Paste:
/// - Paste "image" with image data stays an image (e.g. PowerPoint shapes that also carry text).
/// - Paste "link" with a parsed URL stays a link (e.g. a URL Ablage's stricter text rule rejects).
/// - Paste "file" stays a file with the paths Paste recorded, when the file reference URLs on the
///   pasteboard no longer resolve (file deleted or moved to another volume).
/// Other differences follow Ablage's rules and are counted in the report.
enum PasteContentPreparation {
    /// The snapshot whose classification replaces the full one, or nil to keep Ablage's result.
    /// Representations are never reduced: the item keeps all of them.
    static func overrideSnapshot(
        for snapshot: PasteboardSnapshot,
        classified kind: ItemKind,
        pasteType: PasteItemType,
        preview: PastePreview?
    ) -> PasteboardSnapshot? {
        guard let wanted = pasteType.itemKind, wanted != kind else { return nil }
        let candidate: PasteboardSnapshot?
        switch wanted {
        case .image:
            candidate = ContentClassifier.preferredImageType(in: snapshot).flatMap { type in
                snapshot.firstData(for: type).map { data in
                    PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [.init(type: type, data: data)])])
                }
            }
        case .link:
            candidate = preview?.url
                .flatMap { URL(string: $0.trimmed) }
                .flatMap { $0.scheme != nil && !$0.isFileURL ? SnapshotBuilder.link($0) : nil }
        case .file:
            let urls = preview?.fileURLs ?? []
            candidate = urls.isEmpty ? nil : SnapshotBuilder.files(urls)
        case .text, .color:
            candidate = nil
        }
        guard let candidate, ContentClassifier.classify(candidate).kind == wanted else { return nil }
        return candidate
    }

    /// Classification only (dry run): nothing is written.
    @concurrent
    static func classification(of content: PasteItemContent, pasteType: PasteItemType) async -> Classification {
        let snapshot = ContentPreparer.withoutMarker(content.snapshot)
        var result = ContentClassifier.classify(snapshot)
        if let reduced = overrideSnapshot(for: snapshot, classified: result.kind, pasteType: pasteType, preview: content.preview) {
            result = ContentClassifier.classify(reduced)
        }
        applyLinkTitle(content.preview, to: &result)
        return result
    }

    /// Classification, blob writes and thumbnail, like a capture.
    @concurrent
    static func prepare(
        _ content: PasteItemContent,
        pasteType: PasteItemType,
        preparer: ContentPreparer
    ) async throws -> PreparedContent {
        var prepared = try preparer.prepareNow(content.snapshot)
        let snapshot = ContentPreparer.withoutMarker(content.snapshot)
        if let reduced = overrideSnapshot(
            for: snapshot, classified: prepared.classification.kind, pasteType: pasteType, preview: content.preview
        ) {
            let adjusted: PreparedContent
            do {
                adjusted = try preparer.prepareNow(reduced)
            } catch {
                preparer.blobStore.release(prepared.leases)
                throw error
            }
            prepared.leases += adjusted.leases   // released together by `ItemStore.insert`
            prepared.classification = adjusted.classification
            prepared.thumbnailRef = adjusted.thumbnailRef
            prepared.imageSize = adjusted.imageSize
        }
        applyLinkTitle(content.preview, to: &prepared.classification)
        return prepared
    }

    /// Paste's page title for links, unless the content brought its own.
    static func applyLinkTitle(_ preview: PastePreview?, to classification: inout Classification) {
        guard classification.kind == .link, classification.linkTitle == nil,
              let name = preview?.urlName?.trimmed, !name.isEmpty,
              name != classification.url?.absoluteString, name != preview?.url else { return }
        classification.linkTitle = name
    }
}
