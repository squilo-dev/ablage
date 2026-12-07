import AblageCore
import Foundation
import Observation

/// Content of "Link bearbeiten": address and title.
@MainActor
@Observable
public final class LinkDocument {
    public var address: String
    public var title: String
    @ObservationIgnored public let originalAddress: String
    @ObservationIgnored public let originalTitle: String

    public init(address: String, title: String) {
        self.address = address
        self.title = title
        originalAddress = address
        originalTitle = title
    }

    public convenience init(_ item: ClipItem) {
        self.init(address: item.url?.absoluteString ?? item.text, title: item.linkTitle ?? "")
    }

    /// The parsed address, `nil` when it is not an http(s) or mailto link.
    public var url: URL? { LinkInput.url(from: address) }

    public var isValid: Bool { url != nil }

    public var hasChanges: Bool {
        address.trimmingCharacters(in: .whitespacesAndNewlines) != originalAddress
            || title.trimmingCharacters(in: .whitespacesAndNewlines) != originalTitle
    }

    /// Hint below the address field when it cannot be saved.
    public var validationMessage: String? {
        if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Adresse fehlt." }
        return isValid ? nil : "Nur http-, https- und mailto-Adressen."
    }

    public var trimmedTitle: String? {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
