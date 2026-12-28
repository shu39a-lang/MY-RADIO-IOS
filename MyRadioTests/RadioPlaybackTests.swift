import XCTest
import WebKit
import AVFoundation
@testable import MyRadio

// Runs the shipped page in WebKit. Speech callbacks and unavailable online services
// are simulated; this tests playback control, not speaker output or voice quality.
@MainActor
final class RadioPlaybackTests: XCTestCase, WKNavigationDelegate, WKScriptMessageHandler {
    private var web: WKWebView!
    private var loaded: XCTestExpectation!
    private var finished: XCTestExpectation!
    private var spoken: [String] = []
    private var saved: [String] = []
    private var planRequests = 0

    private func openPage(initialScript: String = "") async throws {
        spoken = []; saved = []; planRequests = 0
        loaded = expectation(description: "Radio page loaded")
        finished = expectation(description: "Program completed")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "radio")
        configuration.userContentController.addUserScript(WKUserScript(
            source: initialScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 820, height: 1180), configuration: configuration)
        web.navigationDelegate = self
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("radio.html")
        try EmbeddedRadioPage.html.write(to: file, atomically: true, encoding: .utf8)
        web.loadFileURL(file, allowingReadAccessTo: folder)
        await fulfillment(of: [loaded], timeout: 60)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any], let type = payload["type"] as? String else { return }
        let id = payload["id"] as? Int ?? 0
        var callback: String?
        switch type {
        case "planUse": planRequests += 1
        case "persistHistory":
            saved.append(payload["value"] as? String ?? "")
            callback = "window.radioHistorySaved({id:\(id),ok:true})"
        case "aiStatus": callback = "window.radioAIStatus({available:false,message:'unavailable'})"
        case "dailyLookup": callback = "window.radioDailyDidFinish({id:\(id),ok:false})"
        case "dayLookup": callback = "window.radioDayDidFinish({id:\(id),ok:false})"
        case "newsLookup": callback = "window.radioNewsDidFinish({id:\(id),ok:false})"
        case "speak":
            let text = payload["text"] as? String ?? ""
            spoken.append(text)
            if text.contains("今日はこれまで") { finished.fulfill() }
            callback = "window.radioSpeechDidFinish(\(id))"
        default: break
        }
        if let callback = callback {
            DispatchQueue.main.async { [weak self] in
                self?.web?.evaluateJavaScript(callback, completionHandler: nil)
            }
        }
    }

    private func verifyProgram(initialScript: String = "") async throws {
        try await openPage(initialScript: initialScript)
        defer { web.configuration.userContentController.removeScriptMessageHandler(forName: "radio"); web = nil }
        _ = try await web.evaluateJavaScript("document.getElementById('play').click(); true")
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertGreaterThan(spoken.count, 3, "The program must include content after its greeting")
        XCTAssertTrue(spoken.first?.contains("ラジオの時間") == true)
        XCTAssertEqual(spoken.filter { $0.contains("今日はこれまで") }.count, 1)
        XCTAssertFalse(saved.isEmpty)
        let log = try await web.evaluateJavaScript("document.getElementById('log').textContent") as? String ?? ""
        XCTAssertFalse(log.contains("保存できません"))
    }

    func testLockedPlanAsksFirstAndResumesAfterPurchase() async throws {
        try await openPage(initialScript: "window.__radioPlan={locked:true,end:0,text:'7日間無料で始める・購入する'};")
        defer { web.configuration.userContentController.removeScriptMessageHandler(forName: "radio"); web = nil }
        _ = try await web.evaluateJavaScript("document.getElementById('play').click(); true")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(planRequests, 1)
        XCTAssertTrue(spoken.isEmpty)
        _ = try await web.evaluateJavaScript("radioPlan({locked:false,end:0,text:''}); radioPlanResume(); true")
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertGreaterThan(spoken.count, 3)
    }

    func testFreshInstallPlaysWithoutNewsOrAI() async throws { try await verifyProgram() }

    func testUnavailableWebStorageUsesNativeHistory() async throws {
        try await verifyProgram(initialScript: "Storage.prototype.setItem=function(){throw new Error('QuotaExceededError')};")
    }

    func testUpgradeWithInvalidSettingsStillPlays() async throws {
        try await verifyProgram(initialScript: """
        window.__myradioSaved={
          myradio:JSON.stringify({sel:['tech','removed-topic'],styleId:'removed-voice'}),
          myradio_unique_v1:JSON.stringify({seen:{already:1},newsTitles:7,queues:{tech:'invalid'},editorialHistory:[null]})
        };
        """)
    }

    func testOriginalMusicIsBundled() throws {
        for name in ["opening", "bgm", "change", "ending", "rim", "quiz", "correct"] {
            XCTAssertNotNil(Bundle.main.url(forResource: "radio_" + name, withExtension: "wav"), name)
        }
    }

    func testGreetingUsesNameAndMusicWithoutSelectedTopics() async throws {
        try await verifyProgram(initialScript: """
        window.__myradioSaved={
          myradio:JSON.stringify({sel:[],styleId:'f1'}),
          myradio_you:JSON.stringify({name:'しゅう',pref:'440000',music:0.35})
        };
        """)
        XCTAssertTrue(spoken.first?.contains("しゅうさん") == true)
    }

    // Uses the running app itself: real page, real native bridge, real speech engine
    // and music together. Word progress only arrives when the engine is speaking.
    func testRealSpeechEngineSpeaksWithMusic() async throws {
        func find(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews { if let web = find(child) { return web } }
            return nil
        }
        var app: WKWebView?
        for _ in 0..<60 {
            app = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }.compactMap { find($0) }.first
            if let app = app, !app.isLoading,
               (try? await app.evaluateJavaScript("typeof startRadio")) as? String == "function" { break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let page = try XCTUnwrap(app)
        _ = try await page.evaluateJavaScript("""
        window.__t0=Date.now();window.__ev=[];
        const __p=window.radioSpeechProgress,__e=window.radioSpeechError;
        window.radioSpeechProgress=function(id,a,b){if(!(a===0&&b===1))__ev.push([Date.now()-__t0,id,a]);__p(id,a,b)};
        window.radioSpeechError=function(r){__ev.push(['error',r.message]);__e(r)};
        document.getElementById('play').click(); true
        """)
        var events = ""
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            events = try await page.evaluateJavaScript("JSON.stringify(__ev)") as? String ?? ""
            if events.components(separatedBy: "[").count > 6 { break }
        }
        print("REAL SPEECH EVENTS", events)
        _ = try await page.evaluateJavaScript("stopRadio(); true")
        XCTAssertFalse(events.contains("error"), events)
        XCTAssertGreaterThan(events.components(separatedBy: "[").count, 6, "No word progress: " + events)
    }

    // Prints what today's real sources turn into. Network trouble is not a failure.
    func testShowWithTodaysRealSources() async throws {
        func find(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews { if let web = find(child) { return web } }
            return nil
        }
        let page = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.compactMap { find($0) }.first)
        _ = try await page.evaluateJavaScript("""
        window.__real='';
        Promise.all([fetchDayPage(),fetchNews('',2).catch(e=>({items:[],error:String(e)})),fetchNews('ゲーム',2).catch(e=>({items:[]}))]).then(([day,top,game])=>{
          const out=['DAY chars '+day.length+' events '+parseDayEvents(day).length,'HEAD '+day.slice(0,300).replace(/\\n/g,' / ')];
          const d=dayItem(day);if(d)out.push(...d.lines.map(l=>l.who+': '+l.text));
          out.push('TOP '+top.items.length+' GAME '+game.items.length);
          for(const n of top.items.slice(0,40))out.push(newsKind(headline(n)).kind+' | '+dayName(n.publishedAt)+' | '+headline(n));
          chooseNews([top.items,game.items]).map((n,i)=>newsItem(n,i===0)).forEach(x=>out.push('--- '+x.newsKind,...x.lines.map(l=>l.who+': '+l.text)));
          window.__real=out.join('\\n')||'empty';
        }).catch(e=>{window.__real='failed '+e}); true
        """)
        var text = ""
        for _ in 0..<40 where text.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            text = try await page.evaluateJavaScript("window.__real") as? String ?? ""
        }
        text.components(separatedBy: "\n").forEach { print("REALSHOW", $0) }
        XCTAssertFalse(text.hasPrefix("failed"), text)
    }

    func testBothHostsHaveNeuralVoices() async throws {
        for style in [10007, 10000] {
            let line = try XCTUnwrap(NeuralVoice.Line(["text": "こんばんは。ラジオの時間です。", "style": style, "speed": 1.1]))
            let data: Data? = await withCheckedContinuation { done in
                NeuralVoice.shared.synthesize(line) { done.resume(returning: $0) }
            }
            let player = try AVAudioPlayer(data: try XCTUnwrap(data))
            XCTAssertGreaterThan(player.duration, 1)
            XCTAssertLessThan(player.duration, 8)
        }
    }
}
