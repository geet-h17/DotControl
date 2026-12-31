import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok   " : "FAIL ", name)
    if !condition { failures += 1 }
}
func message(_ changes: [Int: UInt8]) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 16)
    bytes[0] = 0x0a
    for (index, value) in changes { bytes[index] = value }
    return bytes
}

// Packets and commands
check(MousePacket.parse(message([5: 0x42])) == .key(.double), "double press is read")
check(MousePacket.parse([70]) == .battery(70), "standard battery is read")
if case .status(let status) = MousePacket.parse(message([1: 1, 3: 80, 4: 80, 7: 2])) {
    check(status.airMode && status.battery == 80 && status.dpi == 2400 && status.modelName == "Recording model", "status is read")
} else {
    check(false, "status is read")
}
check(MouseCommand.dpi(1600).bytes == [0x0a, 0x03, 0x22, 53, 0], "speed command")

// Talking
let session = TalkSession()
check(session.key(.holdDown, at: 10) == [.started(.hold)], "holding starts talking")
_ = session.key(.holdUp, at: 11)
check(session.tick(at: 12) == [.stopped(.hold)], "letting go stops talking")

// Lock while dictating
let locked = TalkSession()
locked.locked = true
_ = locked.key(.holdDown, at: 20)
check(locked.key(.single, at: 21) == [] && locked.isTalking && locked.tick(at: 21.5) == [], "locked: a stray press doesn't stop holding")

// Text
let spells = [Snippet(say: "my email", text: "name@example.com")]
check(Snippets.expand("Send it to my email today", spells) == "Send it to name@example.com today", "a spell expands")
check(Snippets.expand("my emails", spells) == "my emails", "a spell needs whole words")
check(Titles.clean("Title: \"Launch Plan.\"") == "Launch Plan", "headline is tidied")

// Safety
check(RecordingFile.isValid("2026-12-31 16.00.00"), "a recording name is accepted")
check(!RecordingFile.isValid("../secrets"), "other paths are refused")
check(CloudSpeech.serverAddress("http://example.com/v1") == nil, "plain http elsewhere is refused")
check(CloudSpeech.serverAddress("http://localhost:8000/v1/") == "http://127.0.0.1:8000/v1", "a local server is allowed")

print(failures == 0 ? "All tests passed." : "\(failures) failed.")
exit(failures == 0 ? 0 : 1)
