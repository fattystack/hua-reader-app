import ReaderCore
import SwiftUI
import WebKit

/// What the chapter page reports back through its script.
enum NovelPageEvent: Equatable {
    /// The document and the page script are in place; styles and the start position can be applied.
    case ready
    /// Position inside the chapter's text, 0...1, with whether its end is on screen, and the screen (page) it is on.
    /// In scroll mode a page is one screen height. The chapter pages before and after the text are not counted.
    case progress(Double, atEnd: Bool, page: Int, pages: Int)
    /// A tap that was not on a link or a selection, as fractions of the view.
    case tap(x: Double, y: Double)
    /// A page turn that could not move further in that direction.
    case edge(forward: Bool)
    /// The previous chapter's card, on the page before the text.
    case previous
    /// The next chapter's card, on the page after the text.
    case next
    /// A link tapped inside the text, as written in the book (relative to the chapter).
    case link(href: String)
}

/// Drives the chapter page: inject the stylesheet, move to a position, turn a page.
@MainActor
final class NovelPageController {
    weak var webView: WKWebView?

    /// `spread` puts two text pages side by side on each screen in paged mode.
    func apply(css: String, paged: Bool, spread: Bool = false) {
        run("window.__novel && window.__novel.setStyle(\(Self.quoted(css)), \(paged), \(spread));")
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

    /// Puts in the chapter pages: the previous chapter's before the text (in pages, when there is one), and after it
    /// the chapter just read with the next one, or no next chapter.
    func setChapters(current: String, previous: String?, next: String?) {
        let titles = [Self.quoted(current), previous.map(Self.quoted) ?? "null", next.map(Self.quoted) ?? "null"]
        run("window.__novel && window.__novel.setChapters(\(titles.joined(separator: ", ")));")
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
            case "previous":
                onEvent(.previous)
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

/// Runs in every chapter: a viewport, the reader's stylesheet, taps, scroll position, page turns and the chapter pages.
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
      // The neighbouring chapters' pages: the previous one before the text, the next one (or the end of the book)
      // after it. In pages each is a screen of its own, outside the page count and the reading position.
      var startBox = null;
      var endBox = null;
      // The page a slide is heading for, so a second tap mid-slide turns from there rather than from halfway.
      var turnTarget = null;
      var touchStart = null;
      // A position being restored on open. WebKit clamps an early scroll to 0 while its scroll view still has the old
      // content size, so the jump is retried for a moment; progress is not reported meanwhile, so 0 never overwrites
      // the saved place. A touch hands the page to the reader.
      var restoring = null;
      var reduceMotion = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;
      // Two text pages side by side on each screen, as set by the reader (the open foldable, an iPad in landscape).
      var spread = false;
      function layout() {
        root.style.setProperty('--novel-vw', window.innerWidth + 'px');
        root.style.setProperty('--novel-vh', window.innerHeight + 'px');
        var two = paged && spread;
        root.style.setProperty('--novel-col', (two ? window.innerWidth / 2 : window.innerWidth) + 'px');
        root.classList.toggle('novel-spread', two);
        if (two) { pad(); }
      }
      // In a spread every chapter card keeps a screen to itself: a blank page beside each card, and one before the
      // end card when the text stops on a left-hand page, so the card starts a screen.
      function padNode(where) {
        var node = document.getElementById('novel-pad-' + where);
        if (!node) { node = document.createElement('div'); node.id = 'novel-pad-' + where; node.className = 'novel-pad'; }
        return node;
      }
      function pad() {
        if (!document.body) { return; }
        var afterStart = padNode('start'), beforeEnd = padNode('gap'), afterEnd = padNode('end');
        if (startBox) { startBox.after(afterStart); } else { afterStart.remove(); }
        if (!endBox) { beforeEnd.remove(); afterEnd.remove(); return; }
        endBox.before(beforeEnd);
        endBox.after(afterEnd);
        beforeEnd.classList.add('off');
        var column = Math.max(1, window.innerWidth / 2);
        var x = endBox.getBoundingClientRect().left + (window.scrollX || window.pageXOffset || 0);
        if (Math.round(x / column) % 2 === 1) { beforeEnd.classList.remove('off'); }
      }
      function length() {
        return paged ? Math.max(0, root.scrollWidth - window.innerWidth) : Math.max(0, root.scrollHeight - window.innerHeight);
      }
      function offset() { return paged ? (window.scrollX || window.pageXOffset || 0) : (window.scrollY || window.pageYOffset || 0); }
      function snap(x) { var w = Math.max(1, window.innerWidth); return Math.round(x / w) * w; }
      function screen() { return Math.max(1, paged ? window.innerWidth : window.innerHeight); }
      // Where the text runs, between the chapter pages when there are any.
      function textStart() { return paged && startBox ? Math.min(screen(), length()) : 0; }
      function textEnd() { return Math.max(textStart(), length() - (paged && endBox ? screen() : 0)); }
      function textLength() { return textEnd() - textStart(); }
      function progression() { var l = textLength(); return l <= 0 ? 1 : Math.min(1, Math.max(0, (offset() - textStart()) / l)); }
      function pageCount() { return Math.max(1, Math.round(textLength() / screen()) + 1); }
      function pageIndex() {
        var l = textLength();
        if (l <= 0) { return 0; }
        var o = offset() - textStart();
        if (o >= l - 2) { return pageCount() - 1; }
        return Math.min(pageCount() - 1, Math.max(0, Math.round(o / screen())));
      }
      // The last of the text is on screen. In pages, a chapter of one page counts once its next page is reached, so
      // opening it does not finish it. In scroll, a chapter that fits on one screen with its end card counts once
      // everything in it has loaded: nothing turns past it there.
      function atEnd() {
        var o = offset();
        if (textLength() > 0) { return o >= textEnd() - 2; }
        if (!paged) { return !!endBox && document.readyState === 'complete'; }
        return !!endBox && length() > 0 && o >= length() - 2;
      }
      // The last place sent. A report that changes nothing the app shows (same page, page count and end, and the
      // fraction moved by less than 0.2%) is not sent: each one crosses to the app and runs on its main thread.
      var lastSent = null;
      var lastSentAt = 0;
      var trailing = null;
      function report() {
        if (restoring !== null) { return; }
        var m = { type: 'progress', value: progression(), atEnd: atEnd(), page: pageIndex(), pages: pageCount() };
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
          var target = Math.max(0, Math.min(length(), textStart() + p * textLength()));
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
        // The book's own stylesheets are in by now, so what shows and what doesn't is known for certain. The end card
        // may not be in yet; then setChapters trims again once it is.
        trimEnd();
        layout();
        if (pendingTarget !== null) { restore(pendingTarget); pendingTarget = null; }
        report();
      });
      // In pages, a swipe past the first or last page turns to the previous or next chapter, as the manga pager does.
      document.addEventListener('touchstart', function (e) {
        // The reader has the page now: a restore waiting for the load event must not pull it back.
        restoring = null;
        pendingTarget = null;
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
      function line(kind, text) {
        var el = document.createElement('span');
        el.className = kind;
        el.textContent = text;
        return el;
      }
      // A chapter's card: a button that opens it, or plain when there is nothing to open.
      function card(kicker, title, message) {
        var el = document.createElement(message ? 'button' : 'div');
        el.className = message ? 'card' : 'card static';
        if (message) {
          el.type = 'button';
          el.addEventListener('click', function (e) { e.preventDefault(); post({ type: message }); });
        }
        el.appendChild(line('kicker', kicker));
        el.appendChild(line('title', title));
        return el;
      }
      function turnPage(id, children) {
        var el = document.createElement('div');
        el.id = id;
        el.className = 'novel-turn';
        children.forEach(function (child) { el.appendChild(child); });
        return el;
      }
      // Chapters often end in things that show nothing: empty paragraphs, a run of line breaks, an empty box left
      // where a site's ad was. In pages they spill past the last line into a column of their own, and the end card,
      // which starts a new column, comes one blank page later. So they are taken out, and the bottom margins and
      // padding around the last of the text go too, as WebKit carries a margin across a column break.
      var blankText = /^[\s\u200b\u200c\u200d\u2060]*$/;
      var shows = { IMG: 1, SVG: 1, VIDEO: 1, AUDIO: 1, CANVAS: 1, PICTURE: 1, OBJECT: 1, EMBED: 1, IFRAME: 1, HR: 1, TABLE: 1, MATH: 1, INPUT: 1, BUTTON: 1, SELECT: 1, TEXTAREA: 1 };
      var breaks = { BR: 1, WBR: 1 };
      var unseen = { SCRIPT: 1, STYLE: 1, TEMPLATE: 1, LINK: 1, META: 1, TITLE: 1 };
      function generates(el, pseudo) {
        var c = window.getComputedStyle(el, pseudo).content;
        return !!c && c !== 'none' && c !== 'normal';
      }
      function blank(node) {
        if (node.nodeType === 3) { return blankText.test(node.data); }
        if (node.nodeType !== 1) { return true; }
        var tag = node.tagName.toUpperCase();
        if (breaks[tag] || unseen[tag]) { return true; }
        if (shows[tag]) { return false; }
        var style = window.getComputedStyle(node);
        if (style.display === 'none') { return true; }
        // A picture or a rule drawn by the book's stylesheet shows, text or not.
        if (style.backgroundImage !== 'none') { return false; }
        if (parseFloat(style.borderTopWidth) || parseFloat(style.borderBottomWidth) || parseFloat(style.borderLeftWidth) || parseFloat(style.borderRightWidth)) { return false; }
        if (generates(node, '::before') || generates(node, '::after')) { return false; }
        for (var child = node.firstChild; child; child = child.nextSibling) { if (!blank(child)) { return false; } }
        return true;
      }
      // Elements from another namespace (an EPUB's epub:switch) have no inline style; they are left as they are.
      function important(node, name, value) {
        if (node.style) { node.style.setProperty(name, value, 'important'); }
      }
      function trimEnd() {
        if (!document.body) { return; }
        var node = endBox ? endBox.previousSibling : document.body.lastChild;
        while (node && node !== startBox) {
          var before = node.previousSibling;
          var tag = node.nodeType === 1 ? node.tagName.toUpperCase() : '';
          if (blank(node)) {
            // Stylesheets and the like stay where they are; they take no room.
            if (node.nodeType === 3 || breaks[tag]) { node.remove(); }
            else if (node.nodeType === 1 && !unseen[tag]) { important(node, 'display', 'none'); }
            node = before;
            continue;
          }
          if (node.nodeType !== 1) { return; }
          important(node, 'margin-bottom', '0');
          important(node, 'padding-bottom', '0');
          if (shows[tag]) { return; }
          node = node.lastChild;
        }
      }
      window.__novel = {
        setStyle: function (css, isPaged, isSpread) {
          // The place is read before anything changes: after the new style (or the other axis, on a switch between
          // pages and scroll) the same offset points at other text, and reading it then kept the pixels, not the place.
          // A reader who has turned past the text to the end card stays at the end, in pages or scroll. A chapter whose text fits on one screen
          // has no length to be through: `progression()` calls that 1, and a restyle that made it longer would then
          // land on its new end, so its place is its start.
          var onEndCard = paged && !!endBox && offset() > textEnd() + 2;
          var place = textLength() > 0 ? progression() : 0;
          paged = !!isPaged;
          spread = !!isSpread;
          style.textContent = css;
          layout();
          window.requestAnimationFrame(function () {
            if (restoring === null) {
              if (onEndCard) { scrollTo(length()); } else { scrollTo(textStart() + place * textLength()); }
            }
            report();
          });
        },
        goTo: function (p) {
          layout();
          var target = Math.max(0, Math.min(1, p));
          if (document.readyState !== 'complete') { pendingTarget = target; }
          // The start of the text is past the previous chapter's page, so it is restored like any other place.
          if (target > 0 || textStart() > 0) { restore(target); return; }
          restoring = null;
          scrollTo(0);
          report();
        },
        goToPage: function (index) {
          restoring = null;
          pendingTarget = null;
          layout();
          var count = pageCount();
          var i = Math.max(0, Math.min(count - 1, index));
          scrollTo(i >= count - 1 ? textEnd() : textStart() + i * screen());
          report();
        },
        page: function (direction) {
          restoring = null;
          pendingTarget = null;
          var step = paged ? window.innerWidth : Math.floor(window.innerHeight * 0.85);
          var current = paged && turnTarget !== null ? turnTarget : offset();
          var max = length();
          if (direction > 0 && current >= max - 2) { post({ type: 'edge', direction: 'next' }); return; }
          if (direction < 0 && current <= 2) { post({ type: 'edge', direction: 'previous' }); return; }
          if (paged) { slideTo(current + direction * step); return; }
          scrollTo(current + direction * step);
          report();
        },
        // The chapter pages, laid out like the manga reader's chapter cards: before the text, the previous chapter;
        // after it, the chapter just finished and the next one, or the end of the book. Titles go in as text.
        setChapters: function (current, previous, next) {
          if (startBox) { startBox.remove(); startBox = null; }
          if (endBox) { endBox.remove(); endBox = null; }
          if (!document.body) { return; }
          if (previous) {
            startBox = turnPage('novel-start', [card('Previous', previous, 'previous'), line('hint', 'Swipe to continue')]);
            document.body.insertBefore(startBox, document.body.firstChild);
          }
          var finished = document.createElement('div');
          finished.className = 'finished';
          finished.appendChild(line('kicker', 'Finished'));
          finished.appendChild(line('title', current || 'This chapter'));
          endBox = turnPage('novel-end', next
            ? [finished, card('Next', next, 'next'), line('hint', 'Swipe to continue')]
            : [finished, card('Next', 'No next chapter', null)]);
          document.body.appendChild(endBox);
          // Until the book's stylesheets are in, an ornament they draw looks empty and would be hidden for good, so
          // a chapter still loading is trimmed by the load handler instead.
          if (document.readyState === 'complete') { trimEnd(); }
          layout();
          report();
        }
      };
      layout();
      post({ type: 'ready' });
    })();
    """#
}
