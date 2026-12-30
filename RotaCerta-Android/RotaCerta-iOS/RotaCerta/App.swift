// Rota Certa para iPhone - desenvolvido por Impercap Saunas.
// O app abre a mesma pagina do Android (pasta www) dentro de um WKWebView
// e oferece as mesmas funcoes nativas: voz, comandos de voz, vibracao,
// tela sempre ligada, GPS e download do mapa offline.

import UIKit
import WebKit
import AVFoundation
import Speech
import CoreLocation
import AudioToolbox

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = WebViewController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

/// Serve os arquivos da pasta www no endereco rotacerta://localhost/...
final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL = Bundle.main.resourceURL!.appendingPathComponent("www")

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst()))
        guard file.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path),
              let data = try? Data(contentsOf: file) else {
            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            task.didReceive(resp)
            task.didFinish()
            return
        }
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": mime(file.pathExtension),
                                                  "Content-Length": String(data.count),
                                                  "Access-Control-Allow-Origin": "*"])!
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "png": return "image/png"
        case "svg": return "image/svg+xml"
        case "pbf": return "application/x-protobuf"
        default: return "application/octet-stream"
        }
    }
}

/// Mantem o cabecalho Range quando o GitHub redireciona o download do mapa.
final class RangeKeeper: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var r = request
        if let range = task.originalRequest?.value(forHTTPHeaderField: "Range") {
            r.setValue(range, forHTTPHeaderField: "Range")
        }
        completionHandler(r)
    }
}

final class WebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate,
                               WKUIDelegate, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {

    private var web: WKWebView!
    private let synth = AVSpeechSynthesizer()
    private let loc = CLLocationManager()
    private var geoActive = false
    private let rangeSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg, delegate: RangeKeeper(), delegateQueue: nil)
    }()

    // Reconhecimento de fala
    private var recognizer: SFSpeechRecognizer?
    private var recRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recTask: SFSpeechRecognitionTask?
    private let audio = AVAudioEngine()
    private var silenceTimer: Timer?
    private var lastHeard = ""
    private var alternatives: [String] = []

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0x1B / 255, green: 0x24 / 255, blue: 0x30 / 255, alpha: 1)

        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(AssetSchemeHandler(), forURLScheme: "rotacerta")
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        let ucc = WKUserContentController()
        ucc.add(self, name: "rc")
        ucc.addUserScript(WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc

        web = WKWebView(frame: .zero, configuration: cfg)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isOpaque = false
        web.backgroundColor = view.backgroundColor
        web.scrollView.backgroundColor = view.backgroundColor
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsBackForwardNavigationGestures = false
        web.navigationDelegate = self
        web.uiDelegate = self
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        loc.delegate = self
        loc.desiredAccuracy = kCLLocationAccuracyBest
        synth.delegate = self

        web.load(URLRequest(url: URL(string: "rotacerta://localhost/index.html")!))
    }

    // MARK: - Ponte JavaScript (mesmos nomes do Android: window.RotaNative)

    static let bridgeJS = """
    (function(){
      var post=function(m){try{window.webkit.messageHandlers.rc.postMessage(m)}catch(e){}};
      window.RotaNative={
        isNative:function(){return true},
        isStore:function(){return true},
        platform:function(){return 'ios'},
        speak:function(t,l){post({a:'speak',t:String(t),l:String(l||'pt-BR')})},
        vibrate:function(p){post({a:'vibrate',p:String(p||'')})},
        keepOn:function(b){post({a:'keepOn',b:!!b})},
        listen:function(l){post({a:'listen',l:String(l||'pt-BR')})},
        stopListen:function(){post({a:'stopListen'})},
        fetchRange:function(id,u,o,n){post({a:'range',id:String(id),u:String(u),o:Number(o),n:Number(n)})}
      };
      // GPS pelo iPhone (o WebView nao tem acesso direto ao GPS neste endereco)
      var W={},seq=0,pend=[],last=null;
      function pos(c){return{coords:{latitude:c.lat,longitude:c.lng,accuracy:c.acc,altitude:null,altitudeAccuracy:null,heading:c.hd>=0?c.hd:null,speed:c.sp>=0?c.sp:null},timestamp:c.t}}
      window.__geo=function(c){last=c;var p=pos(c);var q=pend;pend=[];q.forEach(function(x){try{x[0](p)}catch(e){}});Object.keys(W).forEach(function(k){try{W[k][0](p)}catch(e){}})};
      window.__geoErr=function(code,msg){var e={code:code,message:msg,PERMISSION_DENIED:1,POSITION_UNAVAILABLE:2,TIMEOUT:3};var q=pend;pend=[];q.forEach(function(x){try{x[1]&&x[1](e)}catch(_){}});Object.keys(W).forEach(function(k){try{W[k][1]&&W[k][1](e)}catch(_){}})};
      var G={
        getCurrentPosition:function(ok,bad,o){var ma=o&&o.maximumAge||0;if(last&&Date.now()-last.t<=ma){ok(pos(last));return}var it=[ok,bad];pend.push(it);post({a:'geoOnce'});
          var to=o&&o.timeout;if(to&&isFinite(to)){setTimeout(function(){var i=pend.indexOf(it);if(i<0)return;pend.splice(i,1);try{bad&&bad({code:3,message:'timeout',PERMISSION_DENIED:1,POSITION_UNAVAILABLE:2,TIMEOUT:3})}catch(e){}},to)}},
        watchPosition:function(ok,bad){var id=++seq;W[id]=[ok,bad];post({a:'geoWatch',on:true});return id},
        clearWatch:function(id){delete W[id];if(!Object.keys(W).length)post({a:'geoWatch',on:false})}
      };
      try{Object.defineProperty(navigator,'geolocation',{get:function(){return G},configurable:true})}catch(e){}
    })();
    """

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let a = m["a"] as? String else { return }
        switch a {
        case "speak": speak(m["t"] as? String ?? "", lang: m["l"] as? String ?? "pt-BR")
        case "vibrate": vibrate(m["p"] as? String ?? "")
        case "keepOn": UIApplication.shared.isIdleTimerDisabled = (m["b"] as? Bool) ?? false
        case "listen": listen(lang: m["l"] as? String ?? "pt-BR")
        case "stopListen": stopListening(send: false)
        case "range":
            fetchRange(id: m["id"] as? String ?? "", url: m["u"] as? String ?? "",
                       offset: (m["o"] as? NSNumber)?.int64Value ?? 0,
                       length: (m["n"] as? NSNumber)?.int64Value ?? 0)
        case "geoOnce": startGeo(once: true)
        case "geoWatch":
            if (m["on"] as? Bool) == true { startGeo(once: false) } else { geoActive = false; loc.stopUpdatingLocation() }
        default: break
        }
    }

    private func js(_ code: String) {
        DispatchQueue.main.async { self.web.evaluateJavaScript(code, completionHandler: nil) }
    }

    private func quote(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s], options: [])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    // MARK: Voz

    private func speak(_ text: String, lang: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: lang)
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(u)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Vibracao ("on,off,on,..." em milissegundos)

    private func vibrate(_ pattern: String) {
        let parts = pattern.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        var t = 0.0
        for (i, ms) in parts.enumerated() {
            if i % 2 == 0 && ms > 0 {
                let pulses = max(1, Int(ms / 400))
                for k in 0..<pulses {
                    DispatchQueue.main.asyncAfter(deadline: .now() + (t + Double(k) * 400) / 1000) {
                        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                    }
                }
            }
            t += ms
        }
        if parts.isEmpty { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
    }

    // MARK: Comandos de voz

    private func listen(lang: String) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else { self.js("window.__voiceErr&&window.__voiceErr('permission')"); return }
            AVAudioSession.sharedInstance().requestRecordPermission { ok in
                DispatchQueue.main.async {
                    if ok { self.startRecognition(lang: lang) } else { self.js("window.__voiceErr&&window.__voiceErr('permission')") }
                }
            }
        }
    }

    private func startRecognition(lang: String) {
        stopListening(send: false)
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: lang)), rec.isAvailable else {
            js("window.__voiceErr&&window.__voiceErr('unavailable')"); return
        }
        recognizer = rec
        lastHeard = ""
        alternatives = []
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            recRequest = req
            let input = audio.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
            audio.prepare()
            try audio.start()
            recTask = rec.recognitionTask(with: req) { [weak self] result, error in
                guard let self = self else { return }
                if let r = result {
                    self.lastHeard = r.bestTranscription.formattedString
                    self.alternatives = r.transcriptions.prefix(3).map { $0.formattedString }
                    DispatchQueue.main.async { self.armSilence(1.4) }
                    if r.isFinal { DispatchQueue.main.async { self.stopListening(send: true) } }
                } else if error != nil {
                    DispatchQueue.main.async { self.stopListening(send: true) }
                }
            }
            armSilence(6)
        } catch {
            stopListening(send: false)
            js("window.__voiceErr&&window.__voiceErr('unavailable')")
        }
    }

    private func armSilence(_ secs: Double) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { [weak self] _ in
            self?.stopListening(send: true)
        }
    }

    private func stopListening(send: Bool) {
        silenceTimer?.invalidate(); silenceTimer = nil
        let wasRunning = recTask != nil
        if audio.isRunning { audio.stop() }
        audio.inputNode.removeTap(onBus: 0)
        recRequest?.endAudio(); recRequest = nil
        recTask?.cancel(); recTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard send && wasRunning else { return }
        var list = alternatives.filter { !$0.isEmpty }
        if list.isEmpty && !lastHeard.isEmpty { list = [lastHeard] }
        if list.isEmpty {
            js("window.__voiceErr&&window.__voiceErr('nomatch')")
        } else {
            js("window.__voice&&window.__voice(" + quote(list.joined(separator: " | ")) + ")")
        }
    }

    // MARK: Mapa offline (pedacos do arquivo de mapa)

    private func fetchRange(id: String, url: String, offset: Int64, length: Int64) {
        guard let u = URL(string: url), length > 0 else {
            js("window.__rng&&window.__rng(" + quote(id) + ",null,'bad')"); return
        }
        var req = URLRequest(url: u)
        req.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
        req.setValue("RotaCerta/2.3 (Impercap Saunas; iOS)", forHTTPHeaderField: "User-Agent")
        rangeSession.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let d = data, err == nil, code == 206 || code == 200 {
                var bytes = d
                if code == 200 && Int64(d.count) > length {
                    let start = Int(min(offset, Int64(d.count)))
                    let end = Int(min(offset + length, Int64(d.count)))
                    bytes = d.subdata(in: start..<end)
                }
                self.js("window.__rng&&window.__rng(" + self.quote(id) + ",\"" + bytes.base64EncodedString() + "\")")
            } else {
                let msg = err?.localizedDescription ?? "HTTP \(code)"
                self.js("window.__rng&&window.__rng(" + self.quote(id) + ",null," + self.quote(msg) + ")")
            }
        }.resume()
    }

    // MARK: GPS

    private func startGeo(once: Bool) {
        let st: CLAuthorizationStatus
        if #available(iOS 14.0, *) { st = loc.authorizationStatus } else { st = CLLocationManager.authorizationStatus() }
        switch st {
        case .notDetermined: loc.requestWhenInUseAuthorization()
        case .denied, .restricted:
            js("window.__geoErr&&window.__geoErr(1,'denied')"); return
        default: break
        }
        if once && !geoActive { loc.requestLocation() } else { geoActive = true; loc.startUpdatingLocation() }
        if !once { geoActive = true }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let st: CLAuthorizationStatus
        if #available(iOS 14.0, *) { st = m.authorizationStatus } else { st = CLLocationManager.authorizationStatus() }
        if st == .authorizedWhenInUse || st == .authorizedAlways {
            if geoActive { m.startUpdatingLocation() } else { m.requestLocation() }
        } else if st == .denied || st == .restricted {
            js("window.__geoErr&&window.__geoErr(1,'denied')")
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        let t = Int64(l.timestamp.timeIntervalSince1970 * 1000)
        js("window.__geo&&window.__geo({lat:\(l.coordinate.latitude),lng:\(l.coordinate.longitude),acc:\(l.horizontalAccuracy),sp:\(l.speed),hd:\(l.course),t:\(t)})")
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        js("window.__geoErr&&window.__geoErr(\(denied ? 1 : 2),'gps')")
    }

    // MARK: Links externos (Google Maps, Waze, telefone, WhatsApp, Instagram, site)

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "rotacerta" || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
            decisionHandler(.allow); return
        }
        decisionHandler(.cancel)
        openOutside(url)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openOutside(url) }
        return nil
    }

    private func openOutside(_ url: URL) {
        var u = url
        // iPhone usa "&body=" na mensagem de SMS
        if url.scheme == "sms", url.absoluteString.contains("?body=") {
            u = URL(string: url.absoluteString.replacingOccurrences(of: "?body=", with: "&body=")) ?? url
        }
        UIApplication.shared.open(u, options: [:], completionHandler: nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // Janelas de aviso do JavaScript
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    // Camera e microfone pedidos pela pagina: permite (o iPhone ainda pergunta ao usuario)
    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }
}
