import CryptoKit
import Foundation

/// Downloads the Whisper model inside the app, and checks it before using it.
@MainActor
final class ModelDownload: NSObject, URLSessionDownloadDelegate {
    private nonisolated static let address = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + WhisperJob.modelName
    private nonisolated static let checksum = "e050f7970618a659205450ad97eb95a18d69c9ee"
    static let megabytes = 574

    static var file: URL { return AppFolders.support.appendingPathComponent(WhisperJob.modelName) }

    /// From 0 to 100 while downloading, nil otherwise.
    private(set) var percent: Int?
    private(set) var problem = ""
    var onChange: (() -> Void)?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?

    func start(from address: String = ModelDownload.address) {
        guard percent == nil, let url = URL(string: address) else { return }
        problem = ""
        let free = (try? AppFolders.support.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free = free, free < Int64(ModelDownload.megabytes + 200) * 1_000_000 {
            return fail("There isn't enough free space. The model needs about \(ModelDownload.megabytes) MB.")
        }
        percent = 0
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        self.session = session
        task = session.downloadTask(with: url)
        task?.resume()
        onChange?()
    }

    func cancel() {
        task?.cancel()
        finish()
    }

    private func finish() {
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
        percent = nil
        onChange?()
    }

    private func fail(_ message: String) {
        Log.write("model download: \(message)")
        problem = message
        finish()
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard downloadTask === task, totalBytesExpectedToWrite > 0 else { return }
            let now = min(99, Int(totalBytesWritten * 100 / totalBytesExpectedToWrite))
            if now != percent {
                percent = now
                onChange?()
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard downloadTask === task else { return }
            if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
                return fail("The download failed (error \(status)). Try again later.")
            }
            // The file at this location disappears as soon as this returns, so move it first.
            let part = ModelDownload.file.appendingPathExtension("part")
            try? FileManager.default.removeItem(at: part)
            do { try FileManager.default.moveItem(at: location, to: part) } catch { return fail("The model couldn't be saved.") }
            percent = 100
            onChange?()
            let mine = downloadTask
            DispatchQueue.global(qos: .userInitiated).async {
                let good = ModelDownload.sha1(part) == ModelDownload.checksum
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard self.task === mine, good else {
                            try? FileManager.default.removeItem(at: part)
                            if self.task === mine { self.fail("The downloaded file is damaged. Try again.") }
                            return
                        }
                        try? FileManager.default.removeItem(at: ModelDownload.file)
                        do { try FileManager.default.moveItem(at: part, to: ModelDownload.file) } catch { return self.fail("The model couldn't be saved.") }
                        self.finish()
                    }
                }
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard task === self.task, let error = error else { return }
            fail("The download stopped: \(error.localizedDescription)")
        }
    }

    nonisolated private static func sha1(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        var hash = Insecure.SHA1()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
