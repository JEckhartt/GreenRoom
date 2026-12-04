import Foundation
import UIKit
import Capacitor

// The app's main screen: Capacitor's view controller, plus Green Room's own native plugins.
class MainViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(NativeStreamPlugin())
        bridge?.registerPluginInstance(JanitorBrowserPlugin())
        bridge?.registerPluginInstance(StoryPdfPlugin())
    }
}

// Native connection: sends a proxy request straight from iOS (not from the web view, so without the
// "came from a web page" Origin header some services block) and streams the answer back piece by piece,
// so replies are still written live. Events go to the "ns" listener: head (status + headers), data
// (a chunk, base64) and end (with an error message if it failed).
// Each stream holds a background task, so a reply keeps coming in for the short time iOS allows
// (about 30 seconds) after you switch apps, instead of dying the moment the app is suspended.
@objc(NativeStreamPlugin)
public class NativeStreamPlugin: CAPPlugin, CAPBridgedPlugin, URLSessionDataDelegate {
    public let identifier = "NativeStreamPlugin"
    public let jsName = "NativeStream"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cancel", returnType: CAPPluginReturnPromise)
    ]

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 900
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()
    private var streamIds: [Int: String] = [:]
    private var tasks: [String: URLSessionDataTask] = [:]
    private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]
    private var expiredEarly: Set<String> = [] // expired before start() stored the identifier
    private let lock = NSLock()

    @objc func start(_ call: CAPPluginCall) {
        guard let id = call.getString("id"), let urlString = call.getString("url"), let url = URL(string: urlString) else {
            call.reject("Invalid request")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = call.getString("method") ?? "POST"
        if let headers = call.getObject("headers") {
            for (name, value) in headers {
                if let text = value as? String { request.setValue(text, forHTTPHeaderField: name) }
            }
        }
        if let body = call.getString("body") { request.httpBody = body.data(using: .utf8) }
        let task = session.dataTask(with: request)
        // beginBackgroundTask may be called from any thread; never while holding the lock (the expiration
        // handler runs on the main thread and takes the lock)
        let background = UIApplication.shared.beginBackgroundTask(withName: "GreenRoom stream") { [weak self] in
            // time's up: iOS suspends the app now; the request fails and the app keeps what was written
            self?.endBackgroundTask(id, expired: true)
        }
        lock.lock()
        streamIds[task.taskIdentifier] = id; tasks[id] = task
        // already in the background with no time left, iOS can expire it before it's stored here
        let endNow = expiredEarly.remove(id) != nil
        if background != .invalid && !endNow { backgroundTasks[id] = background }
        lock.unlock()
        if endNow && background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        task.resume()
        call.resolve()
    }

    // Ends the stream's background task, once (later calls find nothing)
    private func endBackgroundTask(_ id: String, expired: Bool = false) {
        lock.lock()
        let background = backgroundTasks.removeValue(forKey: id)
        if background == nil && expired { expiredEarly.insert(id) }
        lock.unlock()
        if let background = background, background != .invalid { UIApplication.shared.endBackgroundTask(background) }
    }

    @objc func cancel(_ call: CAPPluginCall) {
        if let id = call.getString("id") {
            lock.lock(); let task = tasks[id]; lock.unlock()
            task?.cancel()
            endBackgroundTask(id)
        }
        call.resolve()
    }

    private func streamId(_ task: URLSessionTask) -> String? {
        lock.lock(); defer { lock.unlock() }
        return streamIds[task.taskIdentifier]
    }

    // A redirect to the same server (LoreBary sends …/chat/completions to the bare address) keeps the
    // request's headers (the API key) and body; iOS would otherwise drop the Authorization header.
    // Never for another server, so a key can't leak elsewhere.
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var next = request
        if let original = task.originalRequest, original.url?.host == request.url?.host, original.url?.scheme == request.url?.scheme {
            for (name, value) in original.allHTTPHeaderFields ?? [:] where next.value(forHTTPHeaderField: name) == nil {
                next.setValue(value, forHTTPHeaderField: name)
            }
            if response.statusCode == 307 || response.statusCode == 308 {
                next.httpMethod = original.httpMethod
                if next.httpBody == nil { next.httpBody = original.httpBody }
            }
        }
        completionHandler(next)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let id = streamId(dataTask), let http = response as? HTTPURLResponse {
            var headers: [String: String] = [:]
            for (name, value) in http.allHeaderFields { headers[String(describing: name).lowercased()] = String(describing: value) }
            notifyListeners("ns", data: ["id": id, "type": "head", "status": http.statusCode, "headers": headers])
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let id = streamId(dataTask) {
            notifyListeners("ns", data: ["id": id, "type": "data", "b64": data.base64EncodedString()])
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = streamId(task) else { return }
        var event: [String: Any] = ["id": id, "type": "end"]
        if let nsError = error as NSError? {
            event["error"] = nsError.code == NSURLErrorCancelled ? "cancelled" : nsError.localizedDescription
        }
        notifyListeners("ns", data: event)
        lock.lock(); streamIds.removeValue(forKey: task.taskIdentifier); tasks.removeValue(forKey: id); lock.unlock()
        endBackgroundTask(id)
    }
}
