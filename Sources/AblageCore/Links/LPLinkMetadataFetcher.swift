import Foundation
import LinkPresentation
import UniformTypeIdentifiers

/// Fetches link metadata with LinkPresentation (`LPMetadataProvider`): title, favicon and page image.
///
/// One provider per request (LinkPresentation requires that). The provider runs on the main actor; image data is
/// loaded from its item providers and downscaled off the main actor. Cancelling the calling task cancels the fetch
/// and ends it right away.
public struct LPLinkMetadataFetcher: LinkMetadataFetching {
    /// Timeout of the page load inside LinkPresentation.
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 12) {
        self.timeout = timeout
    }

    public func fetch(_ url: URL) async throws -> LinkMetadata {
        guard LinkMetadataService.isFetchable(url) else { throw LinkMetadataError.unsupportedURL }
        let raw = try await Self.load(url, timeout: timeout)
        return await Self.process(raw)
    }

    /// Title and undecoded image data as LinkPresentation delivers them.
    struct RawMetadata: Sendable {
        var title: String?
        var icon: Data?
        var image: Data?
    }

    @MainActor
    static func load(_ url: URL, timeout: TimeInterval) async throws -> RawMetadata {
        let provider = LPMetadataProvider()
        provider.timeout = timeout
        provider.shouldFetchSubresources = true
        let cancel = CancelHandle(provider)
        let metadata = try await withTaskCancellationHandler {
            try await provider.startFetchingMetadata(for: url)
        } onCancel: {
            cancel.cancel()
        }
        try Task.checkCancellation()
        let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let icon = await imageData(from: metadata.iconProvider)
        let image = await imageData(from: metadata.imageProvider)
        return RawMetadata(title: title?.isEmpty == false ? title : nil, icon: icon, image: image)
    }

    /// Loads the first image representation of an item provider. Returns nil at once when the calling task is
    /// cancelled (timeout), also when the provider never calls back.
    @MainActor
    static func imageData(from provider: NSItemProvider?) async -> Data? {
        guard let provider, !Task.isCancelled else { return nil }
        let type = provider.registeredTypeIdentifiers.first { identifier in
            UTType(identifier)?.conforms(to: .image) ?? false
        } ?? UTType.image.identifier
        let (result, continuation) = AsyncStream<Data?>.makeStream()
        let progress = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            continuation.yield(data)
            continuation.finish()
        }
        // Ends with nil when the task is cancelled.
        for await data in result { return data }
        progress.cancel()
        return nil
    }

    @concurrent
    static func process(_ raw: RawMetadata) async -> LinkMetadata {
        LinkMetadata(
            title: raw.title,
            iconData: raw.icon.flatMap(LinkImageProcessing.icon(from:)),
            imageData: raw.image.flatMap(LinkImageProcessing.image(from:))
        )
    }
}

/// Lets the task cancellation handler (any thread) cancel the provider. `LPMetadataProvider.cancel()` may be
/// called from any thread; the provider is otherwise only used on the main actor.
private final class CancelHandle: @unchecked Sendable {
    private let provider: LPMetadataProvider

    init(_ provider: LPMetadataProvider) {
        self.provider = provider
    }

    func cancel() {
        provider.cancel()
    }
}
