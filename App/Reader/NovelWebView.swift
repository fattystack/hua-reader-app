import ReaderCore
import SwiftUI
import WebKit

/// What the chapter page reports back through its script.
enum NovelPageEvent: Equatable {
    /// The document and the page script are in place; styles and the start position can be applied.
    case ready
    /// Position inside the chapter, 0...1, with whether the end is on screen, and the screen (page) it is on.
    /// In scroll mode a page is one screen height.
    case progress(Double, atEnd: Bool, page: Int, pages: Int)
    /// A tap that was not on a link or a selection, as fractions of the view.
    case tap(x: Double, y: Double)
    /// A page turn that could not move further in that direction.
    case edge(forward: Bool)
    /// The "Next chapter" button at the end of the text.
    case next
    /// A link tapped inside the text, as written in the book (relative to the chapter).
    case link(href: String)
}

/// Drives the chapter page: inject the stylesheet, move to a position, turn a page.
@MainActor
final class NovelPageController {
    weak var webView: WKWebView?

    func apply(css: String, paged: Bool) {
        run("window.__novel && window.__novel.setStyle(\(Self.quoted(css)), \(paged));")
    }

    func goTo(_ progression: Double) {
        run("window.__novel && window.__novel.goTo(\(min(1, max(0, progression))));")
    }

    /// Opens page `index` of the chapter (0-based), as counted in `.progress`.
    func goTo(page index: Int) {
        run("window.__novel && window.__novel.goToPage(\(max(0, index)));")
    }

    /// Scrolls one screen (or one page in paged mode). The page reports `.edge` when it cannot.
    func page(forward: Bool) {
        run("window.__novel && window.__novel.page(\(forward ? 1 : -1));")
    }

    func setNext(title: String?) {
        run("window.__novel && window.__novel.setNext(\(title.map(Self.quoted) ?? "null"));")
    }

    private func run(_ script: String) {
        webView?.evaluateJavaScript(script) { _, _ in }
    }

    /// A JavaScript string literal.
    static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data()
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }
}

/// One chapter of a novel in a web view. Resources come from `content` (an EPUB's archive, or a plugin's chapter)
/// under a private scheme, so nothing from the book touches the file system and the book's relative links keep working.
struct NovelWebView: UIViewRepresentable {
    let content: any NovelContent
    let chapterPath: String
    /// A new value loads `chapterPath` again, even when it is the same document.
    let loadToken: Int
    let paged: Bool
    let background: UIColor
    let controller: NovelPageController
    let onEvent: (NovelPageEvent) -> Void

    nonisolated static let scheme = "reader-epub"

    static func url(for path: String) -> URL? {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        return URL(string: "\(scheme)://book/\(encoded)")
    }

    func makeCoordinator() -> Coordinator { Coordinator(onEvent: onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(NovelSchemeHandler(content: content), forURLScheme: Self.scheme)
        configuration.userContentController.addUserScript(
            WKUserScript(source: NovelPageScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )
        configuration.userContentController.add(ScriptMessageProxy(context.coordinator), name: "novel")
        configuration.allowsInlineMediaPlayback = true
        // A book's own scripts never run. The reader's user script and evaluateJavaScript are unaffected by this.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.accessibilityIdentifier = "novel-reader"
        controller.webView = webView
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        webView.scrollView.isPagingEnabled = paged
        webView.scrollView.alwaysBounceVertical = !paged
        webView.scrollView.alwaysBounceHorizontal = false
        if context.coordinator.loadedToken != loadToken {
            context.coordinator.loadedToken = loadToken
            if let url = Self.url(for: chapterPath) {
                webView.load(URLRequest(url: url))
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "novel")
        webView.stopLoading()
    }

    /// Turns script messages into events, and keeps the web view inside the book: only `reader-epub` loads are allowed,
    /// so a book cannot send the reader to a website or fetch anything remote. Messages arrive on the main thread.
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onEvent: (NovelPageEvent) -> Void
        var loadedToken = -1

        init(onEvent: @escaping (NovelPageEvent) -> Void) {
            self.onEvent = onEvent
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let scheme = navigationAction.request.url?.scheme?.lowercased()
            decisionHandler(scheme == NovelWebView.scheme || scheme == "about" ? .allow : .cancel)
        }

        func receive(_ body: Any) {
            guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
            switch type {
            case "ready":
                onEvent(.ready)
            case "progress":
                let value = (message["value"] as? Double) ?? 0
                let pages = max(1, (message["pages"] as? Int) ?? 1)
                let page = min(pages - 1, max(0, (message["page"] as? Int) ?? 0))
                onEvent(.progress(value, atEnd: (message["atEnd"] as? Bool) ?? false, page: page, pages: pages))
            case "tap":
                onEvent(.tap(x: (message["x"] as? Double) ?? 0.5, y: (message["y"] as? Double) ?? 0.5))
            case "edge":
                onEvent(.edge(forward: (message["direction"] as? String) != "previous"))
            case "next":
                onEvent(.next)
            case "link":
                if let href = message["href"] as? String { onEvent(.link(href: href)) }
            default:
                break
            }
        }
    }
}

/// Keeps the user content controller from retaining the coordinator (it holds its handlers strongly).
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var coordinator: NovelWebView.Coordinator?

    init(_ coordinator: NovelWebView.Coordinator) {
        self.coordinator = coordinator
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the book's own frames may drive the reader; a page that somehow got loaded from elsewhere cannot.
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme?.lowercased() == NovelWebView.scheme else { return }
        let body = message.body
        MainActor.assumeIsolated {
            coordinator?.receive(body)
        }
    }
}

/// Serves `reader-epub://book/<path>` from the novel's content. Reads happen off the main thread; replies go back on
/// the main thread, where WebKit started the task. Tasks are kept by identity so a stopped one is dropped.
/// Every reply carries the content's security policy: an EPUB may use only its own files, and a plugin chapter may
/// also show images from the web. Neither may run scripts or make requests of its own.
private final class NovelSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    private let content: any NovelContent
    private let lock = NSLock()
    private var pending: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    init(content: any NovelContent) {
        self.content = content
    }

    /// The entry path in a scheme URL, percent-decoded, without the leading slash.
    static func entryPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.hasPrefix("/") ? String(path.dropFirst()) : path
    }

    // WebKit calls these on the main thread. The task objects are only touched there.
    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask)
        let url: URL? = MainActor.assumeIsolated {
            guard let url = urlSchemeTask.request.url else {
                urlSchemeTask.didFailWithError(URLError(.badURL))
                return nil
            }
            return url
        }
        guard let url else { return }
        lock.lock()
        pending[id] = urlSchemeTask
        lock.unlock()
        let path = Self.entryPath(url)
        let content = self.content
        Task.detached(priority: .userInitiated) { [self] in
            let loaded: Result<NovelResource, any Error>
            do { loaded = .success(try await content.resource(at: path)) } catch { loaded = .failure(error) }
            await MainActor.run { finish(id, url: url, loaded: loaded) }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        lock.lock()
        pending[ObjectIdentifier(urlSchemeTask)] = nil
        lock.unlock()
    }

    @MainActor
    private func finish(_ id: ObjectIdentifier, url: URL, loaded: Result<NovelResource, any Error>) {
        lock.lock()
        let task = pending.removeValue(forKey: id)
        lock.unlock()
        guard let task else { return }
        switch loaded {
        case .success(let resource):
            let headers = [
                "Content-Type": EPUB.isText(mimeType: resource.mimeType) ? "\(resource.mimeType); charset=utf-8" : resource.mimeType,
                "Content-Length": "\(resource.data.count)",
                "Content-Security-Policy": content.contentSecurityPolicy,
            ]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
                task.didFailWithError(URLError(.badServerResponse))
                return
            }
            task.didReceive(response)
            task.didReceive(resource.data)
            task.didFinish()
        case .failure(let error):
            task.didFailWithError(error)
        }
    }
}

/// Runs in every chapter: a viewport, the reader's stylesheet, taps, scroll position, page turns and the end button.
enum NovelPageScript {
    static let source = #"""
    (function () {
      if (window.__novel) { return; }
      var post = function (m) { try { window.webkit.messageHandlers.novel.postMessage(m); } catch (e) {} };
      var root = document.documentElement;
      var head = document.head || root.appendChild(document.createElement('head'));
      var meta = document.createElement('meta');
      meta.name = 'viewport';
      meta.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no';
      head.appendChild(meta);
      var style = document.createElement('style');
      style.id = 'reader-novel-style';
      head.appendChild(style);
      var paged = false;
      var ticking = false;
      var pendingTarget = null;
      var endBox = null;
      // The page a slide is heading for, so a second tap mid-slide turns from there rather than from halfway.
      var turnTarget = null;
      var touchStart = null;
      // A position being restored on open. WebKit clamps an early scroll to 0 while its scroll view still has the old
      // content size, so the jump is retried for a moment; progress is not reported meanwhile, so 0 never overwrites
      // the saved place. A touch hands the page to the reader.
      var restoring = null;
      var reduceMotion = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;
      function layout() {
        root.style.setProperty('--novel-vw', window.innerWidth + 'px');
        root.style.setProperty('--novel-vh', window.innerHeight + 'px');
      }
      function length() {
        return paged ? Math.max(0, root.scrollWidth - window.innerWidth) : Math.max(0, root.scrollHeight - window.innerHeight);
      }
      function offset() { return paged ? (window.scrollX || window.pageXOffset || 0) : (window.scrollY || window.pageYOffset || 0); }
      function snap(x) { var w = Math.max(1, window.innerWidth); return Math.round(x / w) * w; }
      function progression() { var l = length(); return l <= 0 ? 1 : Math.min(1, Math.max(0, offset() / l)); }
      function screen() { return Math.max(1, paged ? window.innerWidth : window.innerHeight); }
      function pageCount() { return Math.max(1, Math.round(length() / screen()) + 1); }
      function pageIndex() {
        var l = length();
        if (l <= 0) { return 0; }
        if (offset() >= l - 2) { return pageCount() - 1; }
        return Math.min(pageCount() - 1, Math.round(offset() / screen()));
      }
      // The last place sent. A report that changes nothing the app shows (same page, page count and end, and the
      // fraction moved by less than 0.2%) is not sent: each one crosses to the app and runs on its main thread.
      var lastSent = null;
      var lastSentAt = 0;
      var trailing = null;
      function report() {
        if (restoring !== null) { return; }
        var l = length();
        var m = { type: 'progress', value: progression(), atEnd: l > 0 && offset() >= l - 2, page: pageIndex(), pages: pageCount() };
        if (lastSent && lastSent.page === m.page && lastSent.pages === m.pages && lastSent.atEnd === m.atEnd
            && Math.abs(lastSent.value - m.value) < 0.002) { return; }
        lastSent = m;
        lastSentAt = Date.now();
        post(m);
      }
      function scrollTo(target) {
        var max = length();
        var clamped = Math.max(0, Math.min(max, target));
        turnTarget = null;
        if (paged) { window.scrollTo(snap(clamped), 0); } else { window.scrollTo(0, clamped); }
      }
      // A tap turn slides to the next page the way a swipe does. Reduce Motion jumps.
      function slideTo(target) {
        var max = length();
        var x = snap(Math.max(0, Math.min(max, target)));
        if (reduceMotion && reduceMotion.matches) { scrollTo(x); return; }
        turnTarget = x;
        window.scrollTo({ left: x, top: 0, behavior: 'smooth' });
      }
      function restore(p) {
        var started = Date.now();
        var token = {};
        restoring = token;
        function attempt() {
          if (restoring !== token) { return; }
          var target = Math.max(0, Math.min(length(), p * length()));
          if (paged) { target = snap(target); }
          scrollTo(target);
          var settled = Math.abs(offset() - target) < 2;
          if ((settled && Date.now() - started > 250) || Date.now() - started > 1500) {
            restoring = null;
            report();
            return;
          }
          window.setTimeout(attempt, 50);
        }
        attempt();
      }
      // While scrolling, at most one report every 150 ms, and one more once scrolling stops, rather than one a frame.
      window.addEventListener('scroll', function () {
        if (turnTarget !== null && Math.abs(offset() - turnTarget) < 2) { turnTarget = null; }
        if (trailing !== null) { window.clearTimeout(trailing); }
        trailing = window.setTimeout(function () { trailing = null; report(); }, 120);
        if (ticking || Date.now() - lastSentAt < 150) { return; }
        ticking = true;
        window.requestAnimationFrame(function () { ticking = false; report(); });
      }, { passive: true });
      window.addEventListener('resize', function () { turnTarget = null; layout(); report(); });
      window.addEventListener('load', function () {
        layout();
        if (pendingTarget !== null) { restore(pendingTarget); pendingTarget = null; }
        report();
      });
      // In pages, a swipe past the first or last page turns to the previous or next chapter, as the manga pager does.
      document.addEventListener('touchstart', function (e) {
        restoring = null;
        if (!paged || e.touches.length !== 1) { touchStart = null; return; }
        touchStart = { x: e.touches[0].clientX, y: e.touches[0].clientY, offset: offset() };
      }, { passive: true });
      // A drag takes over from a slide in progress, so the next tap turns from wherever it leaves the page.
      // A tap does not move, and keeps the target: two quick taps still turn two pages.
      document.addEventListener('touchmove', function (e) {
        if (turnTarget === null || !touchStart || e.touches.length !== 1) { return; }
        if (Math.abs(e.touches[0].clientX - touchStart.x) > 10 || Math.abs(e.touches[0].clientY - touchStart.y) > 10) { turnTarget = null; }
      }, { passive: true });
      document.addEventListener('touchend', function (e) {
        var start = touchStart;
        touchStart = null;
        if (!paged || !start || e.changedTouches.length !== 1) { return; }
        var dx = e.changedTouches[0].clientX - start.x;
        var dy = e.changedTouches[0].clientY - start.y;
        var threshold = Math.max(48, window.innerWidth * 0.12);
        if (Math.abs(dx) < threshold || Math.abs(dx) < Math.abs(dy) * 1.5) { return; }
        var max = length();
        if (dx < 0 && start.offset >= max - 2) { post({ type: 'edge', direction: 'next' }); }
        else if (dx > 0 && start.offset <= 2) { post({ type: 'edge', direction: 'previous' }); }
      }, { passive: true });
      document.addEventListener('touchcancel', function () { touchStart = null; }, { passive: true });
      document.addEventListener('click', function (e) {
        var t = e.target;
        var link = t && t.closest && t.closest('a[href]');
        if (link) { e.preventDefault(); post({ type: 'link', href: link.getAttribute('href') || '' }); return; }
        if (t && t.closest && t.closest('button, input, textarea, select, video, audio, summary')) { return; }
        var s = window.getSelection && window.getSelection();
        if (s && s.type === 'Range' && !s.isCollapsed) { return; }
        post({ type: 'tap', x: e.clientX / Math.max(1, window.innerWidth), y: e.clientY / Math.max(1, window.innerHeight) });
      });
      window.__novel = {
        setStyle: function (css, isPaged) {
          paged = !!isPaged;
          style.textContent = css;
          layout();
          window.requestAnimationFrame(function () { if (restoring === null) { scrollTo(progression() * length()); } report(); });
        },
        goTo: function (p) {
          layout();
          var target = Math.max(0, Math.min(1, p));
          if (document.readyState !== 'complete') { pendingTarget = target; }
          if (target > 0) { restore(target); return; }
          restoring = null;
          scrollTo(0);
          report();
        },
        goToPage: function (index) {
          restoring = null;
          layout();
          var count = pageCount();
          var i = Math.max(0, Math.min(count - 1, index));
          scrollTo(i >= count - 1 ? length() : i * screen());
          report();
        },
        page: function (direction) {
          restoring = null;
          var step = paged ? window.innerWidth : Math.floor(window.innerHeight * 0.85);
          var current = paged && turnTarget !== null ? turnTarget : offset();
          var max = length();
          if (direction > 0 && current >= max - 2) { post({ type: 'edge', direction: 'next' }); return; }
          if (direction < 0 && current <= 2) { post({ type: 'edge', direction: 'previous' }); return; }
          if (paged) { slideTo(current + direction * step); return; }
          scrollTo(current + direction * step);
          report();
        },
        setNext: function (title) {
          if (endBox) { endBox.remove(); endBox = null; }
          if (!document.body) { return; }
          endBox = document.createElement('div');
          endBox.id = 'novel-end';
          if (title) {
            var button = document.createElement('button');
            button.type = 'button';
            button.textContent = 'Next: ' + title;
            button.addEventListener('click', function (e) { e.preventDefault(); post({ type: 'next' }); });
            endBox.appendChild(button);
          } else {
            var note = document.createElement('div');
            note.className = 'note';
            note.textContent = 'The end';
            endBox.appendChild(note);
          }
          document.body.appendChild(endBox);
          report();
        }
      };
      layout();
      post({ type: 'ready' });
    })();
    """#
}
