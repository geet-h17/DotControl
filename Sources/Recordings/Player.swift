import AVFoundation
import Foundation
import Security
import Speech

/// Plays one recording at a time inside the app.
final class Player: NSObject, AVAudioPlayerDelegate {
    private var audio: AVAudioPlayer?
    private(set) var playing = ""
    var onChange: (() -> Void)?

    func toggle(_ name: String) {
        let again = playing == name
        stop()
        if !again, let audio = try? AVAudioPlayer(contentsOf: RecordingStore.file(name, "wav")) {
            audio.delegate = self
            if audio.play() {
                self.audio = audio
                playing = name
            }
        }
        onChange?()
    }

    func stop() {
        audio?.stop()
        audio = nil
        playing = ""
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard player === self.audio else { return }
            self.stop()
            self.onChange?()
        }
    }
}
