import Foundation
import Combine

struct FSUsage: Codable {
    let total_bytes: Int64
    let used_bytes: Int64
    let available_bytes: Int64

    var usedRatio: Double {
        guard total_bytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(used_bytes) / Double(total_bytes)))
    }
}

struct FSEntry: Codable, Identifiable {
    var id: String { path }
    let name: String
    let path: String
    let is_dir: Bool
    let size: Int64?
}

struct FSListResponse: Codable {
    let entries: [FSEntry]
}

@MainActor
final class CubicAPI: NSObject, ObservableObject, URLSessionTaskDelegate {
    @Published var baseURL: String = "http://192.168.18.1"
    @Published var usage: FSUsage?
    @Published var isConnected: Bool = false
    @Published var uploadProgress: Double = 0
    @Published var uploadStatusText: String = ""
    @Published var isUploading: Bool = false

    static let romPlatforms: [String: String] = [
        "col": "col", "gb": "gb", "gbc": "gbc", "gg": "gg",
        "gw": "gw", "lnx": "lnx", "md": "md", "gen": "md",
        "bin": "md", "nes": "nes", "pce": "pce", "sms": "sms"
    ]

    static let saveExtensions: Set<String> = ["sav", "srm", "state", "sta", "rtc"]

    private var uploadContinuation: CheckedContinuation<Void, Error>?

    func refreshUsage() async {
        guard let url = URL(string: "\(baseURL)/api/system/fs/usage") else { return }
        do {
            var req = URLRequest(url: url, timeoutInterval: 5)
            req.httpMethod = "GET"
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                isConnected = false
                return
            }
            let decoded = try JSONDecoder().decode(FSUsage.self, from: data)
            self.usage = decoded
            self.isConnected = true
        } catch {
            self.isConnected = false
        }
    }

    func listDirectory(_ path: String) async throws -> [FSEntry] {
        var comp = URLComponents(string: "\(baseURL)/api/system/fs/list")!
        comp.queryItems = [URLQueryItem(name: "path", value: path)]
        let (data, resp) = try await URLSession.shared.data(from: comp.url!)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(FSListResponse.self, from: data).entries
    }

    func ensureDirectory(_ path: String) async throws {
        var comp = URLComponents(string: "\(baseURL)/api/system/fs/mkdir")!
        comp.queryItems = [URLQueryItem(name: "path", value: path)]
        var req = URLRequest(url: comp.url!)
        req.httpMethod = "POST"
        let (_, _) = try await URLSession.shared.data(for: req)
    }

    func uploadFile(localURL: URL, remotePath: String, contentType: String = "application/octet-stream") async throws {
        let dir = (remotePath as NSString).deletingLastPathComponent
        try? await ensureDirectory(dir)

        var comp = URLComponents(string: "\(baseURL)/api/system/fs/upload")!
        comp.queryItems = [URLQueryItem(name: "path", value: remotePath)]
        var req = URLRequest(url: comp.url!, timeoutInterval: 1800)
        req.httpMethod = "PUT"
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")

        isUploading = true
        uploadProgress = 0
        uploadStatusText = "正在上傳 \((remotePath as NSString).lastPathComponent)..."

        defer {
            isUploading = false
        }

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.uploadContinuation = cont
            let task = session.uploadTask(with: req, fromFile: localURL)
            task.resume()
        }
        uploadProgress = 1.0
        uploadStatusText = "上傳完成！"
        await refreshUsage()
    }

    func downloadFile(remotePath: String) async throws -> URL {
        var comp = URLComponents(string: "\(baseURL)/api/system/fs/file")!
        comp.queryItems = [URLQueryItem(name: "path", value: remotePath)]
        let (tempURL, resp) = try await URLSession.shared.download(from: comp.url!)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let filename = (remotePath as NSString).lastPathComponent
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tempURL, to: dest)
        return dest
    }

    func removeFile(remotePath: String) async throws {
        var comp = URLComponents(string: "\(baseURL)/api/system/fs/remove")!
        comp.queryItems = [URLQueryItem(name: "path", value: remotePath)]
        var req = URLRequest(url: comp.url!)
        req.httpMethod = "POST"
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) else {
            throw URLError(.badServerResponse)
        }
        await refreshUsage()
    }

    // MARK: - URLSessionTaskDelegate
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let p = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in
            self.uploadProgress = min(1.0, max(0.0, p))
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        Task { @MainActor in
            if let error {
                self.uploadContinuation?.resume(throwing: error)
            } else if let http = task.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                self.uploadContinuation?.resume(throwing: URLError(.badServerResponse))
            } else {
                self.uploadContinuation?.resume(returning: ())
            }
            self.uploadContinuation = nil
        }
    }
}
