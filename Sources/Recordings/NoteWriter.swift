import AVFoundation
import Foundation
import Security
import Speech

enum NoteWriter {
    private static var folders: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.local/bin", home + "/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", home + "/.npm-global/bin", home + "/.bun/bin"]
    }

    static var tool: String? {
        return folders.map { $0 + "/claude" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func ollamaModels(done: @escaping ([String]) -> Void) {
        Web.send("http://127.0.0.1:11434/api/tags", timeout: 3) { result in
            let list = (try? result.get())?["models"] as? [[String: Any]] ?? []
            // The first one is used until you pick. Llama 2 is old and weak at this, so it goes last.
            done(list.compactMap { $0["name"] as? String }.sorted {
                ($0.hasPrefix("llama2") ? 1 : 0, $0) < ($1.hasPrefix("llama2") ? 1 : 0, $1)
            })
        }
    }

    /// Why notes can't be written yet, or nil when they can.
    static func problem(_ choice: AIChoice, localModels: [String]) -> String? {
        switch choice.provider {
        case .claudeCode: return tool == nil ? "Claude Code isn't installed on this Mac." : nil
        case .ollama: return localModels.isEmpty ? "Open the Ollama app, with at least one model downloaded." : nil
        case .anthropic: return Keys.has("anthropic") ? nil : "Add your Anthropic API key first."
        case .openai: return Keys.has("openai") ? nil : "Add your OpenAI API key first."
        }
    }

    static func write(for name: String, transcript: String, template: NoteTemplate, choice: AIChoice, localModels: [String],
                      done: @escaping (_ problem: String?) -> Void) {
        if let problem = problem(choice, localModels: localModels) { return done(problem) }
        guard !transcript.isEmpty else { return done("There's no transcript to work from.") }
        let prompt = choice.prompt(template)
        let save: (Result<String, AIError>) -> Void = { result in
            switch result {
            case .failure(let error): done(error.message)
            case .success(let text):
                let notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !notes.isEmpty else { return done("The model sent nothing back.") }
                do {
                    try notes.write(to: RecordingStore.file(name, "md"), atomically: true, encoding: .utf8)
                    done(nil)
                } catch {
                    done("The notes couldn't be saved.")
                }
            }
        }
        switch choice.provider {
        case .claudeCode: claudeCode(prompt, transcript, save)
        case .ollama:
            let model = localModels.contains(choice.ollamaModel) ? choice.ollamaModel : localModels[0]
            ollama(model, prompt, transcript, save)
        case .anthropic: anthropic(choice.anthropicModel, prompt, transcript, save)
        case .openai: openai(choice.openaiModel, prompt, transcript, save)
        }
    }

    private static func claudeCode(_ prompt: String, _ transcript: String, _ done: @escaping (Result<String, AIError>) -> Void) {
        // An empty folder, so no project files or settings are picked up.
        let folder = AppFolders.support.appendingPathComponent("Notes workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        runTool(tool!, ["-p", prompt, "--tools", "", "--strict-mcp-config", "--no-session-persistence"],
                input: transcript, folder: folder, path: folders.joined(separator: ":"), timeout: 300) { output, status in
            if status == 0 { return done(.success(output)) }
            Log.write("notes ended with status \(status)")
            done(.failure(AIError(message: "Open Terminal and run claude once to check you're signed in.")))
        }
    }

    private static func ollama(_ model: String, _ prompt: String, _ transcript: String, _ done: @escaping (Result<String, AIError>) -> Void) {
        // Ollama cuts off long input unless it's given enough room.
        let room = min(32_768, max(4096, transcript.utf8.count / 2 + 2048))
        let body = Web.json(["model": model, "stream": false, "options": ["num_ctx": room],
                             "messages": [["role": "system", "content": prompt], ["role": "user", "content": transcript]]])
        Web.send("http://127.0.0.1:11434/api/chat", headers: ["content-type": "application/json"], body: body) { result in
            done(result.map { ($0["message"] as? [String: Any])?["content"] as? String ?? "" })
        }
    }

    private static func anthropic(_ model: String, _ prompt: String, _ transcript: String, _ done: @escaping (Result<String, AIError>) -> Void) {
        var headers = ["content-type": "application/json", "x-api-key": Keys.read("anthropic") ?? "", "anthropic-version": "2026-10-21"]
        var request: [String: Any] = ["model": model, "max_tokens": 16000, "system": prompt,
                                      "messages": [["role": "user", "content": transcript]]]
        if model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-sonnet-5-") || model.hasPrefix("claude-fable-5") {
            // If a safety check declines, let the service pick another model.
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
            request["fallbacks"] = "default"
        }
        Web.send("https://api.anthropic.com/v1/messages", headers: headers, body: Web.json(request)) { result in
            done(result.flatMap { reply in
                if reply["stop_reason"] as? String == "refusal" { return .failure(AIError(message: "The model declined this recording.")) }
                let blocks = reply["content"] as? [[String: Any]] ?? []
                var text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
                if reply["stop_reason"] as? String == "max_tokens" { text += "\n\n(Cut short: the notes reached the length limit.)" }
                return .success(text)
            })
        }
    }

    private static func openai(_ model: String, _ prompt: String, _ transcript: String, _ done: @escaping (Result<String, AIError>) -> Void) {
        let headers = ["content-type": "application/json", "authorization": "Bearer " + (Keys.read("openai") ?? "")]
        let body = Web.json(["model": model, "instructions": prompt, "input": transcript, "store": false])
        Web.send("https://api.openai.com/v1/responses", headers: headers, body: body) { result in
            done(result.map { reply in
                let items = reply["output"] as? [[String: Any]] ?? []
                return items.flatMap { $0["content"] as? [[String: Any]] ?? [] }
                    .filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
            })
        }
    }
}
