import SwiftUI
import WebKit

enum PageRole: String { case browse, player }

/// One of the two web pages: the feed, or the watch page shown full size or as the mini window.
@MainActor final class Page: NSObject, WKNavigationDelegate, WKUIDelegate {
    let role: PageRole
    let web: WKWebView
    unowned let browser: Browser
    private let bridge = Bridge()
    private var urlWatch: NSKeyValueObservation?
    var playing = false

    init(role: PageRole, browser: Browser) {
        self.role = role
        self.browser = browser
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        // WKWebView omits these tokens, so sites treat it as an unknown browser.
        config.applicationNameForUserAgent = "Version/17.6 Mobile/15E148 Safari/604.1"
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 760), configuration: config)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = role == .browse
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 15 / 255, green: 15 / 255, blue: 15 / 255, alpha: 1)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        bridge.page = self
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "votNative")
        urlWatch = web.observe(\.url) { [weak self] web, _ in
            MainActor.assumeIsolated {
                guard let self, let url = web.url else { return }
                self.browser.pageMoved(self, to: url)
            }
        }
    }

    func load(_ url: URL) { web.load(URLRequest(url: url)) }

    func run(_ code: String) { web.evaluateJavaScript(code, completionHandler: nil) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { return decisionHandler(.allow) }
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.absoluteString == "about:blank" { return decisionHandler(.allow) }
        guard url.scheme == "https", let host = url.host else { return decisionHandler(.cancel) }
        guard YouTubeLinks.isYouTube(host) || YouTubeLinks.isGoogle(host) else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { UIApplication.shared.open(url) }
            return
        }
        // Videos belong to the player page, everything else to the feed.
        let isVideo = YouTubeLinks.videoId(url) != nil
        if isVideo != (role == .player) && (isVideo || YouTubeLinks.isYouTube(host) || role == .player) {
            decisionHandler(.cancel)
            browser.open(url)
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        bridge.cancelAll()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        browser.pageLoaded(self)
        #if targetEnvironment(simulator)
        guard role == .browse, ProcessInfo.processInfo.arguments.contains("--smoke") else { return }
        webView.callAsyncJavaScript("""
            if (!window.__smokeVOT || !window.__votubeExtensionsLoaded || !window.__votubeGmBridgeReady ||
                typeof GM.xmlHttpRequest !== 'function' || GM_getValue('responseLanguage') !== 'ru') return false;
            GM_setValue('votube_sb_enabled', true);
            GM_setValue('votube_highlight_skip', true);
            let blocked = false;
            try { await GM.xmlHttpRequest({url:'https://example.invalid/blocked'}); }
            catch (_) { blocked = true; }
            let result = await webkit.messageHandlers.votNative.postMessage({type:'storageSet',key:'test',rawJson:'{}'});
            return blocked && result === true && !!document.querySelector('#votube-skip-highlight');
        """, arguments: [:], in: nil, in: .page) { result in
            if (try? result.get() as? Bool) == true {
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? Data("ok".utf8).write(to: url.appendingPathComponent("smoke"))
            }
        }
        #endif
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let code = (error as NSError).code
        // 102: the navigation was handed to the other page.
        guard code != NSURLErrorCancelled, code != 102 else { return }
        browser.announce("Не удалось открыть страницу. Проверьте сеть и обновите.")
        browser.pageLoaded(self)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { browser.pageCrashed(self) }
}

@MainActor final class Browser: NSObject, ObservableObject {
    static let releases = URL(string: "https://github.com/ferzmaz/votube/releases")!
    static let source = "https://raw.githubusercontent.com/ferzmaz/votube/main/ios/source.json"
    @Published var banner: String?
    @Published var update: String?
    @Published var values = UserDefaults.standard.dictionary(forKey: "gm") as? [String:String] ?? [:]
    private(set) lazy var browse = Page(role: .browse, browser: self)
    private(set) lazy var player = Page(role: .player, browser: self)
    weak var shell: ShellViewController?

    private var videoId: String?
    private var position = 0.0
    private var pauseOnFirstPlay = false
    private var scripts: [(source: String, atStart: Bool)] = []
    private var resetBanner: Task<Void, Never>?

    private var pages: [Page] { [browse, player] }

    override init() {
        super.init()
        for (key, value) in ["responseLanguage": "ru", "defaultVolume": 100, "autoVolume": 15,
                            "enabledAutoVolume": true, "enabledSmartDucking": true, "showVideoSlider": true,
                            "sendErrorReports": false, "useAudioDownload": false] as [String:Any] {
            if values[key] == nil { values[key] = Self.json(["v": value]) }
        }
        do {
            for name in ["vot_ios_bridge", "ios_shell", "app_shell", "votube_extensions", "vot-min.user"] {
                guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                var code = try String(contentsOf: url, encoding: .utf8)
                #if targetEnvironment(simulator)
                if name == "vot-min.user" {
                    code += "\nwindow.__smokeVOT = typeof vot.bootstrapContentScript === 'function';"
                }
                #endif
                // The page must not find the bridge of the shared script.
                if name == "app_shell" { code += "\n;delete globalThis.YttShell;" }
                scripts.append((Self.wrap(code), !["votube_extensions", "vot-min.user"].contains(name)))
            }
        } catch {
            banner = "Не удалось загрузить VOT. Переустановите приложение."
        }
        installScripts()
        #if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--smoke") {
            browse.web.loadHTMLString("<html><body><h1>VOTube</h1></body></html>", baseURL: YouTubeLinks.home)
            return
        }
        if let index = arguments.firstIndex(of: "--open"), index + 1 < arguments.count, let url = URL(string: arguments[index + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { url.path == "/sample" ? self.openSample() : self.open(url) }
        }
        #endif
        home()
        Task { await checkUpdate() }
    }

    /// SideStore / AltStore installs updates. This only tells the user that one exists.
    private func checkUpdate() async {
        struct Source: Decodable {
            struct App: Decodable { struct Version: Decodable { let version: String }; let versions: [Version] }
            let apps: [App]
        }
        guard let url = URL(string: Self.source),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let latest = try? JSONDecoder().decode(Source.self, from: data).apps.first?.versions.first?.version,
              let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              latest.compare(current, options: .numeric) == .orderedDescending else { return }
        update = latest
        announce("Доступна VOTube \(latest). Обновите её в SideStore или AltStore.")
    }

    // MARK: Pages

    func home() { open(YouTubeLinks.home) }

    /// Shows any YouTube address in the page it belongs to.
    func open(_ url: URL) {
        if let id = YouTubeLinks.videoId(url) { return openVideo(id, url: YouTubeLinks.watch(id, like: url)) }
        if shell?.state == .expanded { shell?.minimize() }
        browse.load(url)
    }

    private func openVideo(_ id: String, url: URL) {
        browse.run("window.__yttShell && __yttShell.pauseAll()")
        if id == videoId, shell?.state != .hidden { shell?.expand(); return }
        videoId = id
        position = 0
        pauseOnFirstPlay = false
        playback(player, false)
        shell?.swipeBlocked = false
        shell?.setProgress(0)
        shell?.setStripColor(nil)
        shell?.showPoster(id)
        player.load(url)
        shell?.expand()
    }

    #if targetEnvironment(simulator)
    /// YouTube refuses to play for build servers, so the tests check playback on a page with the same structure.
    private func openSample() {
        videoId = "sample"
        player.web.loadHTMLString("""
            <html><head><meta name="viewport" content="width=device-width"></head>
            <body style="margin:0;background:#111;color:#fff"><div id="player-container-id"><div id="movie_player">
            <video playsinline autoplay loop style="width:100%;display:block" src="https://media.w3.org/2010/05/sintel/trailer.mp4"></video>
            </div></div><h2>Sample</h2><script>
            document.addEventListener('visibilitychange', () => { if (document.hidden) document.querySelector('video').pause(); });
            </script></body></html>
            """, baseURL: YouTubeLinks.watch("sample"))
        shell?.expand()
    }
    #endif

    func closePlayer() {
        videoId = nil
        player.playing = false
        player.run("window.__yttShell && __yttShell.pauseAll()")
        shell?.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.videoId == nil { self.player.load(URL(string: "about:blank")!) }
        }
    }

    func togglePlayback() {
        player.run("(() => { const v = document.querySelector('#movie_player video'); if (v) v.paused ? v.play() : v.pause(); })()")
    }

    /// Also called when YouTube changes the address from script, without loading a page.
    func pageMoved(_ page: Page, to url: URL) {
        let id = YouTubeLinks.videoId(url)
        if page === browse {
            guard let id else { return }
            open(YouTubeLinks.watch(id, like: url))
            if page.web.canGoBack { page.web.goBack() }
        } else if let id {
            if videoId != nil, id != videoId { videoId = id; position = 0 }
        } else if let current = videoId, YouTubeLinks.isYouTube(url.host) {
            // The watch page moved on by itself: show that page in the feed and keep the video as a mini window.
            let seconds = Int(position), wasPlaying = player.playing
            playback(player, false)
            shell?.showPoster(current)
            player.load(YouTubeLinks.watch(current, at: seconds))
            pauseOnFirstPlay = !wasPlaying
            shell?.minimize()
            browse.load(url)
        }
    }

    func pageLoaded(_ page: Page) {
        page.run("window.__yttSetBackground && __yttSetBackground(\(backgroundSound))")
        guard page === player else { return }
        page.run("window.__yttShell && __yttShell.setMini(\(shell?.state == .mini))")
        let id = videoId
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if self.videoId == id { self.shell?.hidePoster() }
        }
    }

    /// iOS drops the page when memory runs low. The same video reopens at the same second.
    func pageCrashed(_ page: Page) {
        playback(page, false)
        if page === browse {
            if page.web.url == nil { home() } else { page.web.reload() }
            return
        }
        guard let id = videoId else { return }
        pauseOnFirstPlay = UIApplication.shared.applicationState != .active
        shell?.showPoster(id)
        player.load(YouTubeLinks.watch(id, at: Int(position)))
    }

    private var backgroundSound: Bool { setting("votube_background", true).wrappedValue }

    func enteredBackground() {
        if !backgroundSound { pages.forEach { $0.web.pauseAllMediaPlayback(completionHandler: nil) } }
    }

    // MARK: Calls from ios_shell.js and app_shell.js

    func shellCall(_ method: String, _ args: [Any], from page: Page) {
        func number(_ index: Int) -> Double { index < args.count ? (args[index] as? NSNumber)?.doubleValue ?? 0 : 0 }
        func link() -> URL? {
            guard let raw = args.first as? String, let url = URL(string: raw), ["https", "http"].contains(url.scheme) else { return nil }
            return url
        }
        switch method {
        case "openVideo", "browse":
            if let url = link(), YouTubeLinks.isYouTube(url.host) { open(url) }
        case "openExternal":
            guard let url = link() else { return }
            if YouTubeLinks.isYouTube(url.host) { open(url) } else { UIApplication.shared.open(url) }
        case "minimize":
            page.web.closeAllMediaPresentations(completionHandler: nil)
            shell?.minimize()
        case "onOverlayChanged":
            if page === player { shell?.swipeBlocked = args.first as? Bool ?? false }
        case "onVideoRect" where page === player:
            shell?.setVideoRect(CGRect(x: number(0), y: number(1), width: number(2), height: number(3)))
        case "onProgress" where page === player:
            guard number(1) > 0 else { return }
            position = number(0)
            shell?.setProgress(number(0) / number(1))
        case "onColor" where page === player && args.count == 3:
            shell?.setStripColor(UIColor(red: number(0) / 255, green: number(1) / 255, blue: number(2) / 255, alpha: 1))
        case "onPlayback": playback(page, args.first as? Bool ?? false)
        case "onPip" where args.first as? Bool == true && shell?.state == .expanded: shell?.minimize()
        case "onPipUnavailable": announce("Картинка в картинке недоступна для этого видео.")
        default: break
        }
    }

    private func playback(_ page: Page, _ playing: Bool) {
        page.playing = playing && (page === browse || videoId != nil)
        if page === player { shell?.setPlaying(page.playing) }
        guard page.playing else { return }
        let other = page === player ? browse : player
        if other.playing { other.run("window.__yttShell && __yttShell.pauseAll()") }
        guard page === player else { return }
        shell?.hidePoster()
        if pauseOnFirstPlay {
            pauseOnFirstPlay = false
            player.run("window.__yttShell && __yttShell.pauseAll()")
        }
    }

    // MARK: Scripts and settings

    private static func wrap(_ source: String) -> String {
        """
        (function() {
          if (!['https://youtube.com','https://www.youtube.com','https://m.youtube.com',
                'https://music.youtube.com'].includes(location.origin)) return;
          \(source)
        })();
        """
    }

    private static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private func installScripts() {
        let setup = Self.wrap("globalThis.__votubeIosInitialStorage = \(Self.json(values));")
        for page in pages {
            let controller = page.web.configuration.userContentController
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(source: setup, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            for script in scripts {
                controller.addUserScript(WKUserScript(
                    source: script.source.replacingOccurrences(of: "__YTT_ROLE__", with: page.role.rawValue),
                    injectionTime: script.atStart ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: true))
            }
        }
    }

    /// Saves a value and passes it on to the pages that did not make the change themselves.
    func store(_ key: String, _ raw: String?, from origin: Page? = nil) {
        guard key.utf8.count <= 200, (raw?.utf8.count ?? 0) <= 262144,
              values[key] != raw, values[key] != nil || values.count < 512 else { return }
        let old = values[key] ?? ""
        values[key] = raw
        UserDefaults.standard.set(values, forKey: "gm")
        installScripts()
        for page in pages where page !== origin {
            page.web.callAsyncJavaScript("window.__votNativeStorageChanged?.(key,old,raw)",
                arguments: ["key": key, "old": old, "raw": raw ?? ""], in: nil, in: .page, completionHandler: nil)
        }
        if key == "votube_background" { pages.forEach { $0.run("window.__yttSetBackground && __yttSetBackground(\(backgroundSound))") } }
    }

    func setting<T>(_ key: String, _ fallback: T) -> Binding<T> {
        Binding(get: {
            guard let raw = self.values[key],
                  let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any]
            else { return fallback }
            return obj["v"] as? T ?? fallback
        }, set: { self.store(key, Self.json(["v": $0])) })
    }

    func announce(_ text: String) {
        banner = text
        resetBanner?.cancel()
        resetBanner = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { self?.banner = nil }
        }
    }
}

@MainActor final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var page: Page?
    private let transport = Transport()
    private var tasks: [String: Task<[String:Any], Never>] = [:]

    func cancelAll() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              [0,443].contains(origin.port),
              ["www.youtube.com", "youtube.com", "m.youtube.com", "music.youtube.com"].contains(origin.host),
              let page, let data = message.body as? [String:Any] else { return (nil, "Invalid origin or message") }
        let id = data["id"] as? String ?? ""
        switch data["type"] as? String {
        case "storageSet", "storageDelete":
            if let key = data["key"] as? String { page.browser.store(key, data["rawJson"] as? String, from: page) }
        case "xhrAbort": tasks[id]?.cancel()
        case "xhrRequest":
            guard !id.isEmpty, tasks[id] == nil, tasks.count < 20 else { return (nil, "Invalid or busy request") }
            let task = Task { [transport] in await transport.send(data, id: id) }
            tasks[id] = task
            defer { tasks[id] = nil }
            return (await task.value, nil)
        case "notify":
            if let text = data["text"] as? String { page.browser.announce(String(text.prefix(220))) }
        case "shell":
            if let method = data["method"] as? String { page.browser.shellCall(method, data["args"] as? [Any] ?? [], from: page) }
        default: break
        }
        return (true, nil)
    }
}
