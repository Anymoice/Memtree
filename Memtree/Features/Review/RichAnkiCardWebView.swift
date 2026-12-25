import Foundation
import MindAnkiCore
import SwiftUI
import WebKit

/// Auto-sizing native `WKWebView` renderer for external styled Anki cards.
///
/// Preserves the card's original `notetype.css`, HTML layout, colored spans/highlights,
/// tables, `<details><summary>` collapsible sections, `{{hint:…}}` drawers, custom JS
/// `onclick` folding blocks, Anki `.nightMode` / `.night_mode` dark-mode selectors,
/// local media images, and `[sound:…]` audio controls.
struct RichAnkiCardContainer: View {
    let projection: CardProjection
    let revealed: Bool
    var onDoubleTap: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var contentHeight: CGFloat = 180

    private var activeHTML: String {
        if revealed {
            if let back = projection.richBackHTML, !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return back
            }
        }
        return projection.richFrontHTML ?? ""
    }

    var body: some View {
        RichAnkiCardWebView(
            bodyHTML: Self.upgradeSoundTokens(in: activeHTML),
            customCSS: projection.richCSS ?? "",
            isDarkMode: colorScheme == .dark,
            dynamicHeight: $contentHeight,
            onDoubleTap: onDoubleTap
        )
        .frame(maxWidth: .infinity)
        .frame(height: max(120, contentHeight))
    }

    /// Converts Anki `[sound:xxx.mp3]` tokens into compact inline HTML5 `<audio>` players
    /// resolved directly against `AppPaths.mediaDirectory()`.
    static func upgradeSoundTokens(in html: String) -> String {
        guard html.contains("[sound:") else { return html }
        var out = ""
        var cursor = html.startIndex
        while let open = html.range(of: "[sound:", range: cursor..<html.endIndex) {
            out += html[cursor..<open.lowerBound]
            guard let close = html.range(of: "]", range: open.upperBound..<html.endIndex) else {
                out += html[open.lowerBound...]
                break
            }
            let filename = String(html[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !filename.isEmpty, !filename.contains(".."), !filename.contains("/") {
                let escaped = filename
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "\"", with: "&quot;")
                out += "<span class=\"ma-audio-wrap\"><audio controls preload=\"none\" src=\"\(escaped)\"></audio></span>"
            }
            cursor = close.upperBound
        }
        out += html[cursor...]
        return out
    }
}

@MainActor
private struct RichAnkiCardWebView {
    let bodyHTML: String
    let customCSS: String
    let isDarkMode: Bool
    @Binding var dynamicHeight: CGFloat
    var onDoubleTap: (() -> Void)? = nil

    static let heightHandlerName = "memtreeHeight"
    static let doubleTapHandlerName = "memtreeDoubleTap"

    func composeDocumentHTML() -> String {
        let nightClasses = isDarkMode ? "card nightMode night_mode" : "card"
        let fg = isDarkMode ? "#F2F2F7" : "#1C1C1E"
        let secondaryFg = isDarkMode ? "#AEAEB2" : "#636366"
        let detailsBg = isDarkMode ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.035)"
        let detailsBorder = isDarkMode ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.10)"
        let hrColor = isDarkMode ? "rgba(255,255,255,0.15)" : "rgba(0,0,0,0.12)"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>
        :root {
            color-scheme: \(isDarkMode ? "dark" : "light");
        }
        * {
            box-sizing: border-box;
        }
        html, body {
            margin: 0 !important;
            padding: 0 !important;
            background: transparent !important;
            color: \(fg);
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Helvetica Neue", sans-serif;
            font-size: 17px;
            line-height: 1.62;
            word-wrap: break-word;
            overflow-wrap: break-word;
            -webkit-text-size-adjust: 100%;
        }
        #ma-card-root {
            padding: 2px 2px 6px 2px;
            width: 100%;
            overflow-x: auto;
        }
        img, svg, video {
            max-width: 100% !important;
            height: auto !important;
            border-radius: 8px;
        }
        hr, hr#answer {
            border: none;
            border-top: 1px solid \(hrColor);
            margin: 16px 0;
        }
        table {
            border-collapse: collapse;
            width: 100%;
            margin: 10px 0;
            font-size: 0.95em;
        }
        th, td {
            border: 1px solid \(detailsBorder);
            padding: 7px 10px;
            text-align: left;
        }
        th {
            background: \(detailsBg);
            font-weight: 600;
        }
        details, .anki-hint {
            margin: 10px 0;
            padding: 9px 13px;
            border-radius: 11px;
            background: \(detailsBg);
            border: 1px solid \(detailsBorder);
        }
        summary, .anki-hint-summary {
            cursor: pointer;
            font-weight: 600;
            user-select: none;
            -webkit-user-select: none;
            outline: none;
            padding: 2px 0;
        }
        details[open] > summary {
            margin-bottom: 8px;
            padding-bottom: 6px;
            border-bottom: 1px dashed \(detailsBorder);
        }
        .cloze {
            font-weight: 700;
            color: #F0883E;
            background: rgba(240, 136, 62, 0.15);
            padding: 1px 6px;
            border-radius: 6px;
        }
        .ma-audio-wrap audio {
            height: 32px;
            max-width: 240px;
            vertical-align: middle;
            margin: 4px 0;
        }
        blockquote {
            margin: 10px 0;
            padding: 6px 12px;
            border-left: 3px solid #F0883E;
            color: \(secondaryFg);
            background: \(detailsBg);
            border-radius: 0 8px 8px 0;
        }
        </style>
        <style id="anki-notetype-css">
        \(customCSS)
        </style>
        <style>
        /* Ensure transparent outer card frame blends cleanly with Memtree's native card container */
        html, body {
            background-color: transparent !important;
        }
        </style>
        </head>
        <body class="\(nightClasses)">
        <div id="ma-card-root" class="\(nightClasses)">
        \(bodyHTML)
        </div>
        <script>
        (function() {
            function reportHeight() {
                var root = document.getElementById('ma-card-root');
                if (!root) return;
                var h = Math.ceil(root.getBoundingClientRect().height + 8);
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(Self.heightHandlerName)) {
                    window.webkit.messageHandlers.\(Self.heightHandlerName).postMessage(h);
                }
            }
            function isInteractiveTarget(el) {
                if (!el || !el.closest) return false;
                return !!el.closest('summary, details > summary, audio, video, a, button, input, .anki-hint-summary');
            }
            var lastDoubleSignal = 0;
            function notifyDoubleTap(e) {
                if (e && isInteractiveTarget(e.target)) return;
                var now = Date.now();
                if (now - lastDoubleSignal < 350) return;
                lastDoubleSignal = now;
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(Self.doubleTapHandlerName)) {
                    window.webkit.messageHandlers.\(Self.doubleTapHandlerName).postMessage(true);
                }
            }
            if (typeof ResizeObserver !== 'undefined') {
                var ro = new ResizeObserver(function() { reportHeight(); });
                var el = document.getElementById('ma-card-root');
                if (el) ro.observe(el);
            }
            document.addEventListener('dblclick', function(e) {
                notifyDoubleTap(e);
            }, false);
            var lastTouchEnd = 0;
            var lastTouchX = 0;
            var lastTouchY = 0;
            document.addEventListener('touchend', function(e) {
                if (!e.changedTouches || e.changedTouches.length !== 1) return;
                if (isInteractiveTarget(e.target)) return;
                var t = e.changedTouches[0];
                var now = Date.now();
                var dt = now - lastTouchEnd;
                var dist = Math.hypot(t.clientX - lastTouchX, t.clientY - lastTouchY);
                if (dt > 30 && dt < 340 && dist < 36) {
                    lastTouchEnd = 0;
                    notifyDoubleTap(e);
                } else {
                    lastTouchEnd = now;
                    lastTouchX = t.clientX;
                    lastTouchY = t.clientY;
                }
            }, { passive: true });
            document.addEventListener('toggle', function() {
                reportHeight();
                setTimeout(reportHeight, 60);
            }, true);
            document.addEventListener('click', function() {
                setTimeout(reportHeight, 30);
                setTimeout(reportHeight, 160);
            }, true);
            window.addEventListener('load', function() {
                reportHeight();
                setTimeout(reportHeight, 80);
            });
            reportHeight();
            setTimeout(reportHeight, 40);
        })();
        </script>
        </body>
        </html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: RichAnkiCardWebView
        var lastLoadedHTML: String = ""
        nonisolated let scratchFilename = ".ma-card-\(UUID().uuidString).html"

        init(_ parent: RichAnkiCardWebView) {
            self.parent = parent
        }

        deinit {
            if let dir = try? AppPaths.mediaDirectory() {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(scratchFilename))
            }
        }

        func loadHTMLIfNeeded(_ html: String, into webView: WKWebView) {
            guard html != lastLoadedHTML else { return }
            lastLoadedHTML = html
            let cacheKey = html.hashValue
            if let cachedH = RichAnkiHeightCache.shared.height(for: cacheKey),
               abs(parent.dynamicHeight - cachedH) > 1.5 {
                parent.dynamicHeight = cachedH
            }
            if let mediaDir = try? AppPaths.mediaDirectory() {
                let fileURL = mediaDir.appendingPathComponent(scratchFilename)
                if (try? Data(html.utf8).write(to: fileURL, options: .atomic)) != nil {
                    webView.loadFileURL(fileURL, allowingReadAccessTo: mediaDir)
                    return
                }
            }
            webView.loadHTMLString(html, baseURL: try? AppPaths.mediaDirectory())
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == RichAnkiCardWebView.doubleTapHandlerName {
                parent.onDoubleTap?()
                return
            }
            guard message.name == RichAnkiCardWebView.heightHandlerName else { return }
            let rawHeight: CGFloat?
            if let num = message.body as? NSNumber {
                rawHeight = CGFloat(truncating: num)
            } else if let d = message.body as? Double {
                rawHeight = CGFloat(d)
            } else {
                rawHeight = nil
            }
            if let h = rawHeight, h.isFinite, h > 20 {
                let clamped = min(max(ceil(h), 80), 20_000)
                RichAnkiHeightCache.shared.store(clamped, for: lastLoadedHTML.hashValue)
                if abs(parent.dynamicHeight - clamped) > 1.5 {
                    parent.dynamicHeight = clamped
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                if url.scheme == "http" || url.scheme == "https" {
                    #if os(macOS)
                    NSWorkspace.shared.open(url)
                    #else
                    UIApplication.shared.open(url)
                    #endif
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    static func makeConfiguredWebView(coordinator: Coordinator) -> WKWebView {
        let contentController = WKUserContentController()
        contentController.add(WeakScriptHandler(target: coordinator), name: heightHandlerName)
        contentController.add(WeakScriptHandler(target: coordinator), name: doubleTapHandlerName)
        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        let webView: WKWebView
        #if os(macOS)
        webView = NonScrollingMacWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        #else
        webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        #endif
        webView.navigationDelegate = coordinator
        return webView
    }
}

/// Prevents `WKUserContentController` from creating a strong retain cycle with `Coordinator`.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

#if os(macOS)
private final class NonScrollingMacWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        // Forward vertical scroll wheel events to the outer SwiftUI review ScrollView!
        nextResponder?.scrollWheel(with: event)
    }
}

extension RichAnkiCardWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let webView = Self.makeConfiguredWebView(coordinator: context.coordinator)
        context.coordinator.loadHTMLIfNeeded(composeDocumentHTML(), into: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.loadHTMLIfNeeded(composeDocumentHTML(), into: nsView)
    }
}
#else
extension RichAnkiCardWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let webView = Self.makeConfiguredWebView(coordinator: context.coordinator)
        context.coordinator.loadHTMLIfNeeded(composeDocumentHTML(), into: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.loadHTMLIfNeeded(composeDocumentHTML(), into: uiView)
    }
}
#endif

@MainActor
private final class RichAnkiHeightCache {
    static let shared = RichAnkiHeightCache()
    private var heights: [Int: CGFloat] = [:]

    func height(for key: Int) -> CGFloat? {
        heights[key]
    }

    func store(_ height: CGFloat, for key: Int) {
        if heights.count > 400 {
            heights.removeAll(keepingCapacity: true)
        }
        heights[key] = height
    }
}
