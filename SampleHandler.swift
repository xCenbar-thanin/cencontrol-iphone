import CoreImage
import ReplayKit

/// Runs only while the person has started a broadcast in Apple's own sheet. iOS shows a red bar or
/// red clock the whole time, and the person can stop it from there or from Control Center.
/// It sends small JPEG pictures to the CenControl server for the one session they said yes to.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ci = CIContext()
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "cencontrol.send")
    private var timer: DispatchSourceTimer?
    private var busy = false, last: CFTimeInterval = 0, latest: Data?, failures = 0
    private var server = "", key = "", session = ""
    private lazy var http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard Shared.works else { return stop(L("Could not read the CenControl settings. Install the app again.")) }
        server = Shared.server; key = Shared.key; session = Shared.session
        guard Shared.safe(server), !key.isEmpty, !session.isEmpty else { return stop(L("Open CenControl and press Allow first.")) }
        // A still screen gives no new pictures, so the last one is sent again. That also notices End on the website.
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.again() }
        t.resume()
        timer = t
    }

    override func broadcastFinished() {
        timer?.cancel()
        let s = session
        session = ""
        Shared.session = ""
        Shared.sentAt = nil
        guard !s.isEmpty else { return }
        // Tell the website the person stopped. Wait briefly, because iOS ends the extension right after this.
        let done = DispatchSemaphore(value: 0)
        Task { _ = try? await Shared.agent(["op": "session", "id": s, "answer": "ended"], server: server, key: key); done.signal() }
        _ = done.wait(timeout: .now() + 3)
    }

    override func processSampleBuffer(_ buffer: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let now = CACurrentMediaTime()
        lock.lock()
        let skip = session.isEmpty || busy || now - last < 0.12 // about 8 pictures a second at most
        if !skip { busy = true; last = now }
        lock.unlock()
        if skip { return }

        var image = CIImage(cvPixelBuffer: pixels)
        if let n = CMGetAttachment(buffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: n.uint32Value) { image = image.oriented(o) }
        let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpg = ci.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [quality: 0.55]) else { return free() }
        send(jpg)
    }

    private func free() { lock.lock(); busy = false; lock.unlock() }

    private func again() {
        lock.lock()
        let jpg = latest, ok = !busy && !session.isEmpty && CACurrentMediaTime() - last > 1.5
        if ok { busy = true; last = CACurrentMediaTime() }
        lock.unlock()
        if ok, let jpg { send(jpg) }
    }

    private func send(_ jpg: Data) {
        guard let url = URL(string: "\(server)/api/remote?s=\(session)") else { return free() }
        lock.lock(); latest = jpg; lock.unlock()
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        http.uploadTask(with: r, from: jpg) { [weak self] _, res, err in
            guard let self else { return }
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            self.free()
            if status == 410 { return self.stop(L("The session ended.")) }
            if status == 200 { self.failures = 0; Shared.sentAt = Date(); return }
            self.failures += 1
            if err != nil, self.failures >= 15 { self.stop(L("Lost the connection to the server.")) }
        }.resume()
    }

    private func stop(_ why: String) {
        lock.lock(); session = ""; lock.unlock()
        Shared.session = ""
        finishBroadcastWithError(NSError(domain: "CenControl", code: 1, userInfo: [NSLocalizedDescriptionKey: why]))
    }
}
