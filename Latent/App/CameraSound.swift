import AVFoundation
import QuartzCore

/// Plays the camera's own small noises, for those who switched them on. They mix with whatever is playing, are quiet when the silent switch is on, and let go of
/// the loudspeaker when nothing has made a sound for a while. (iOS plays its own shutter sound for every photo.)
final class CameraSound: @unchecked Sendable {
    static let shared = CameraSound()

    private let queue = DispatchQueue(label: "latent.sound", qos: .userInteractive)

    // Only touched on `queue`. Built when first needed, after the session is set to mix: touching an engine's output before that makes iOS take the app for the
    // main audio, which pauses music.
    private var engine: AVAudioEngine?
    private var voices: [AVAudioPlayerNode] = []        // a few, so one click doesn't cut off the last
    private var next = 0
    private var sounds: [Feel: AVAudioPCMBuffer] = [:]
    private var used = 0.0
    private var watching = false

    private static let patience = 6.0
    private static let late = 0.05

    static func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    }

    /// Starting the loudspeaker takes a moment: done as a finger lands, so that the first click isn't late.
    func wake() { queue.async { _ = self.wakeNow() } }

    func sleep() { queue.async { self.rest() } }

    /// `together`: called once it's known when the sound will be heard (as in `CACurrentMediaTime`), or with nil if it can't be.
    func play(_ feel: Feel, together: ((Double?) -> Void)? = nil) {
        let asked = CACurrentMediaTime()
        queue.async { [self] in
            guard let sound = sound(of: feel), wakeNow(), feel.canWait || CACurrentMediaTime() - asked < Self.late else { together?(nil); return }
            let voice = voices[next]
            next = (next + 1) % voices.count
            if let together {
                let start = CACurrentMediaTime() + 0.02
                voice.scheduleBuffer(sound, at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start)), options: .interrupts)
                // Headphones without a wire can be a quarter of a second behind: the hand won't wait that long.
                together(start + min(AVAudioSession.sharedInstance().outputLatency, 0.05))
            } else {
                voice.scheduleBuffer(sound, at: nil, options: .interrupts)
            }
            voice.play()
        }
    }

    // MARK: on the queue

    private func sound(of feel: Feel) -> AVAudioPCMBuffer? {
        if let s = sounds[feel] { return s }
        guard let wave = SoundWorkshop.sound(of: feel), let format = AVAudioFormat(standardFormatWithSampleRate: SoundWorkshop.rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wave.count)),
              let out = buffer.floatChannelData?[0] else { return nil }
        for (i, x) in wave.enumerated() { out[i] = x }
        buffer.frameLength = buffer.frameCapacity
        sounds[feel] = buffer
        return buffer
    }

    private func wakeNow() -> Bool {
        used = CACurrentMediaTime()
        if engine == nil {
            Self.configureSession()
            guard let format = AVAudioFormat(standardFormatWithSampleRate: SoundWorkshop.rate, channels: 1) else { return false }
            let e = AVAudioEngine()
            voices = (0..<4).map { _ in AVAudioPlayerNode() }
            for v in voices { e.attach(v); e.connect(v, to: e.mainMixerNode, format: format) }
            engine = e
        }
        guard let engine else { return false }
        if !engine.isRunning {                              // also after headphones came or went, or a call
            do { try engine.start() } catch { return false }
        }
        restWhenIdle()
        return true
    }

    private func rest() {
        guard let engine, engine.isRunning else { return }
        voices.forEach { $0.stop() }
        engine.stop()
    }

    private func restWhenIdle() {
        guard !watching else { return }
        watching = true
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self else { return }
            self.watching = false
            guard self.engine?.isRunning == true else { return }
            if CACurrentMediaTime() - self.used < Self.patience { self.restWhenIdle() } else { self.rest() }
        }
    }
}
