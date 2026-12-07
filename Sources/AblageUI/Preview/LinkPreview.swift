import AppKit
import Observation
import SwiftUI
import WebKit

/// Link: the page in a built-in browser (only with "Linkvorschauen laden"), over a card with the fetched
/// preview image, title and URL. The card stays when the page cannot be loaded and in snapshots.
struct LinkPreview: View {
    var payload: LinkPayload
    /// Load the live page (setting on, http(s), not in snapshots).
    var live: Bool
    @ViewState private var page = LinkPageState()

    var body: some View {
        VStack(spacing: 0) {
            LinkAddressBar(payload: payload, isLoading: live && page.phase == .loading)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            ZStack {
                LinkCard(payload: payload)
                if live {
                    LinkWebView(url: payload.url, state: page)
                        .opacity(page.phase == .loaded ? 1 : 0)
                }
                if live, page.phase == .failed {
                    VStack {
                        Spacer()
                        Text("Seite konnte nicht geladen werden.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 14)
                    }
                }
            }
        }
    }
}

/// Favicon, title and URL above the page.
struct LinkAddressBar: View {
    var payload: LinkPayload
    var isLoading: Bool

    var body: some View {
        HStack(spacing: 10) {
            LinkIcon(icon: payload.icon, size: 20, isMail: payload.isMail)
            VStack(alignment: .leading, spacing: 1) {
                if let title = payload.title {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                Text(payload.url.absoluteString)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }
}

/// Preview image (or a large favicon), title and host, centred.
struct LinkCard: View {
    var payload: LinkPayload

    var body: some View {
        VStack(spacing: 16) {
            if let image = payload.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 640, maxHeight: 360)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            } else {
                LinkIcon(icon: payload.icon, size: 64, isMail: payload.isMail)
            }
            VStack(spacing: 6) {
                if let title = payload.title {
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                Text(GermanFormat.host(of: payload.url))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 640)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension LinkPayload {
    var isMail: Bool { url.scheme?.lowercased() == "mailto" }
}

/// The fetched favicon, else a link symbol (envelope for mailto).
struct LinkIcon: View {
    var icon: NSImage?
    var size: CGFloat
    var isMail = false

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.2, style: .continuous))
        } else {
            Image(systemName: isMail ? "envelope" : "link")
                .font(.system(size: size * 0.6, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: size, height: size)
        }
    }
}

/// Load state of the embedded page.
@MainActor
@Observable
final class LinkPageState {
    enum Phase: Equatable { case loading, loaded, failed }
    var phase: Phase = .loading
}

/// The page in a `WKWebView`: no persistent cookies or storage, no autoplay. Links that open new windows go
/// to the default browser.
struct LinkWebView: NSViewRepresentable {
    var url: URL
    var state: LinkPageState

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = true
        webView.setAccessibilityLabel("Webseite")
        context.coordinator.load(url, in: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.state = state
        if context.coordinator.requested != url { context.coordinator.load(url, in: webView) }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var state: LinkPageState
        var requested: URL?

        init(state: LinkPageState) {
            self.state = state
        }

        func load(_ url: URL, in webView: WKWebView) {
            requested = url
            state.phase = .loading
            webView.load(URLRequest(url: url, timeoutInterval: 20))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.phase = .loaded
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            if state.phase != .loaded { state.phase = .failed }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }
            if state.phase != .loaded { state.phase = .failed }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
            if ["http", "https", "about", "data", "blob"].contains(scheme) { return .allow }
            // mailto:, tel: and app links: hand to the system only when the user clicked them.
            if navigationAction.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}
