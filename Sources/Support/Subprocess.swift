import AVFoundation
import Foundation
import Speech

/// Runs a command-line tool off the main thread and returns its output on the main thread.
func runTool(_ path: String, _ arguments: [String], input: String? = nil, folder: URL? = nil, path extraPath: String? = nil,
             timeout: Double, done: @escaping (_ output: String, _ status: Int32) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let folder = folder { process.currentDirectoryURL = folder }
        if let extraPath = extraPath {
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = extraPath + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
            process.environment = environment
        }
        let output = Pipe()
        let stdin = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        do {
            try process.run()
        } catch {
            DispatchQueue.main.async { done("", -1) }
            return
        }
        DispatchQueue.global().async {
            if let input = input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try? stdin.fileHandleForWriting.close()
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        let text = String(data: data, encoding: .utf8) ?? ""
        let status = process.terminationStatus
        DispatchQueue.main.async { done(text, status) }
    }
}
