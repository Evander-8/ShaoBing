import Foundation

struct MediaDownloadBuffer {
    let limit: Int
    private(set) var data = Data()

    func accepts(status: Int, length: Int64) -> Bool {
        status == 200 && length <= limit
    }

    mutating func append(_ chunk: Data) -> Bool {
        guard chunk.count <= limit - data.count else { return false }
        data.append(chunk)
        return true
    }
}

final class MediaDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Transfer {
        var buffer: MediaDownloadBuffer
        let continuation: CheckedContinuation<Data?, Never>
    }

    private static let delegate = MediaDownloader()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 3
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()
    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    static func fetch(_ url: URL, limit: Int) async -> Data? {
        guard !Task.isCancelled else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("no-referrer", forHTTPHeaderField: "Referrer-Policy")
        let task = session.dataTask(with: request)
        if Task.currentPriority <= .low { task.priority = URLSessionTask.lowPriority }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let start = delegate.lock.withLock {
                    guard !Task.isCancelled else { return false }
                    delegate.transfers[task.taskIdentifier] = Transfer(
                        buffer: MediaDownloadBuffer(limit: limit), continuation: continuation
                    )
                    return true
                }
                if start { task.resume() } else { continuation.resume(returning: nil) }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let accepted = lock.withLock {
            transfers[dataTask.taskIdentifier]?.buffer.accepts(status: status, length: response.expectedContentLength) == true
        }
        if !accepted { finish(dataTask, success: false) }
        completionHandler(accepted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let accepted = lock.withLock { transfers[dataTask.taskIdentifier]?.buffer.append(data) == true }
        if !accepted {
            dataTask.cancel()
            finish(dataTask, success: false)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task, success: error == nil)
    }

    private func finish(_ task: URLSessionTask, success: Bool) {
        let transfer = lock.withLock { transfers.removeValue(forKey: task.taskIdentifier) }
        guard let transfer else { return }
        transfer.continuation.resume(returning: success ? transfer.buffer.data : nil)
    }
}
