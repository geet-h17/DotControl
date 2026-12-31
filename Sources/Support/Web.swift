import AVFoundation
import Foundation
import Security
import Speech

struct AIError: Error { let message: String }

/// Plain web requests to the model you chose. Answers come back on the main thread.
enum Web {
    static func send(_ address: String, headers: [String: String] = [:], body: Data? = nil, timeout: Double = 600,
                     done: @escaping (Result<[String: Any], AIError>) -> Void) {
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: timeout)
        if let body = body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async {
                if status == 200, let json = json {
                    done(.success(json))
                    return
                }
                Log.write("model request failed: status \(status)")
                let said = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String
                done(.failure(AIError(message: said ?? error?.localizedDescription ?? "status \(status)")))
            }
        }.resume()
    }

    static func json(_ value: [String: Any]) -> Data { return (try? JSONSerialization.data(withJSONObject: value)) ?? Data() }
}
