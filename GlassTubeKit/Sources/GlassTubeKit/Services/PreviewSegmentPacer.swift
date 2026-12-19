@preconcurrency import AVFoundation
import Foundation
import GlassTubeCore

/// Paces preview-segment requests through `RequestPacer` and answers each one with a 302
/// redirect to its `https://` URL (copying any HTTP `Range` header for `EXT-X-BYTERANGE`).
final class PreviewSegmentPacer: @unchecked Sendable {
    private let lock = NSLock()
    private var pacer: RequestPacer<ObjectIdentifier>
    private var waiting: [ObjectIdentifier: (request: AVAssetResourceLoadingRequest, url: URL)] = [:]
    private var pacingTask: Task<Void, Never>?

    init(interval: Duration = ScrubPreviews.segmentInterval) {
        self.pacer = RequestPacer<ObjectIdentifier>(interval: interval)
    }

    func enqueue(_ loadingRequest: AVAssetResourceLoadingRequest, segment: URL) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            waiting[key] = (loadingRequest, segment)
            pacer.add(key)
            if pacingTask == nil {
                pacingTask = Task { [weak self] in await self?.drain() }
            }
        }
    }

    func cancel(_ loadingRequest: AVAssetResourceLoadingRequest) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            waiting.removeValue(forKey: key)
            pacer.remove(key)
        }
    }

    private func drain() async {
        while true {
            let (turn, entry) = lock.withLock {
                let turn = pacer.next(now: .now)
                switch turn {
                case .start(let key): return (turn, waiting.removeValue(forKey: key))
                case .idle: pacingTask = nil
                case .wait: break
                }
                return (turn, nil)
            }
            switch turn {
            case .idle: return
            case .wait(let duration): try? await Task.sleep(for: duration)
            case .start:
                guard let entry, !entry.request.isCancelled else { continue }
                var redirect = URLRequest(url: entry.url)
                if let range = entry.request.request.value(forHTTPHeaderField: "Range") {
                    redirect.setValue(range, forHTTPHeaderField: "Range")
                }
                entry.request.redirect = redirect
                entry.request.response = HTTPURLResponse(
                    url: entry.url, statusCode: 302, httpVersion: nil,
                    headerFields: ["Location": entry.url.absoluteString])
                entry.request.finishLoading()
            }
        }
    }
}
