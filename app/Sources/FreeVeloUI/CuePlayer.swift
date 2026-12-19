import AVFoundation
import VeloCore

/// The sounds of the countdown: a short beep for each count, and a longer, higher one when the
/// step changes. They are generated here, so the app needs no sound files.
@MainActor
final class CuePlayer {
    private let countdown = CuePlayer.beep(frequency: 880, seconds: 0.15)
    private let change = CuePlayer.beep(frequency: 1320, seconds: 0.5)

#if os(iOS)
    init() {
        // The beeps are heard over music, and with the screen locked and the silent switch on,
        // as the `audio` background mode allows.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
    }
#endif

    func play(_ cue: StepCue) {
        let player = cue == .change ? change : countdown
        player?.currentTime = 0
        player?.play()
    }

    private static func beep(frequency: Double, seconds: Double) -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(data: wave(frequency: frequency, seconds: seconds))
        // Loads the sound now, so that the first beep is not late.
        player?.prepareToPlay()
        return player
    }

    /// A sine tone as a 16-bit mono WAV file.
    private static func wave(frequency: Double, seconds: Double) -> Data {
        let rate = 44_100
        let count = Int(seconds * Double(rate))
        // A short fade at each end avoids clicks.
        let fade = Double(rate) * 0.01

        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        text("RIFF")
        number(UInt32(36 + count * 2))
        text("WAVEfmt ")
        number(UInt32(16))  // size of the format
        number(UInt16(1))  // PCM
        number(UInt16(1))  // channels
        number(UInt32(rate))
        number(UInt32(rate * 2))  // bytes a second
        number(UInt16(2))  // bytes a frame
        number(UInt16(16))  // bits a sample
        text("data")
        number(UInt32(count * 2))
        for index in 0..<count {
            let envelope = min(Double(index) / fade, Double(count - 1 - index) / fade, 1)
            let sine = sin(2 * .pi * frequency * Double(index) / Double(rate))
            number(Int16(sine * envelope * 0.6 * Double(Int16.max)))
        }
        return data
    }
}
