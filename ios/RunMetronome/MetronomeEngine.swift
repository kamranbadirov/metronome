import AVFoundation
import Combine

/// Plays the run/rest cycle.
///
/// The audio session is `.playback` with `.mixWithOthers`, so the beat keeps going with the
/// screen locked or another app open, and it plays on top of music instead of pausing it.
///
/// A cycle is a list of small buffers queued back to back on one player node, so the beat is
/// timed by the audio clock, not by timers. Two cycles are always queued ahead.
final class MetronomeEngine: ObservableObject {
    struct Settings: Equatable {
        var cadence: Int        // steps per minute
        var onMinutes: Double
        var offMinutes: Double  // 0 = continuous beat
    }

    @Published private(set) var isRunning = false
    /// Wall-clock time at which the current cycle pattern started (position 0).
    @Published private(set) var startDate: Date?
    /// Length of one full cycle, and of its run part, in seconds.
    @Published private(set) var cycleSeconds: Double = 240
    @Published private(set) var onSeconds: Double = 60
    @Published private(set) var isContinuous = false
    @Published var errorMessage: String?
    var isSoundOn = true {
        didSet { engine.mainMixerNode.outputVolume = isSoundOn ? 1 : 0 }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let sampleRate: Double = 44_100
    private let format: AVAudioFormat
    private var cycle: [AVAudioPCMBuffer] = []
    private var settings = Settings(cadence: 163, onMinutes: 1, offMinutes: 3)
    /// Bumped on every restart, so completion callbacks from an old queue are ignored.
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: .main) { [weak self] _ in
            // Headphones plugged in or removed: the engine stops and must be restarted.
            self?.resync()
        })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Control

    func start(_ new: Settings) {
        settings = new
        errorMessage = nil
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            buildCycle()
            isRunning = true
            try begin(at: 0)
        } catch {
            fail(error)
        }
    }

    func stop() {
        generation += 1
        player.stop()
        engine.stop()
        isRunning = false
        startDate = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Apply new settings while running. A cadence change keeps the place in the round;
    /// a change to the minutes starts a new round.
    func update(_ new: Settings) {
        guard new != settings else { return }
        let sameShape = new.onMinutes == settings.onMinutes && new.offMinutes == settings.offMinutes
            && new.offMinutes > 0
        let offset = sameShape ? position() : 0
        let keepStart = sameShape ? startDate : nil
        settings = new
        guard isRunning else { return }
        buildCycle()
        do {
            try begin(at: offset)
            if let keepStart { startDate = keepStart }
        } catch {
            fail(error)
        }
    }

    /// Seconds into the current cycle, by the wall clock.
    func position(at date: Date = Date()) -> Double {
        guard let startDate, cycleSeconds > 0 else { return 0 }
        let elapsed = max(0, date.timeIntervalSince(startDate))
        return elapsed.truncatingRemainder(dividingBy: cycleSeconds)
    }

    // MARK: - Scheduling

    private func begin(at offset: Double) throws {
        generation += 1
        let gen = generation
        player.stop()
        if !engine.isRunning { try engine.start() }
        enqueue(skipping: Int(offset * sampleRate), generation: gen)
        enqueue(skipping: 0, generation: gen)
        player.play()
        if startDate == nil || offset == 0 {
            startDate = Date().addingTimeInterval(-offset)
        }
    }

    /// Queue one cycle. `skip` frames at the front are dropped, so playback can join mid-cycle.
    private func enqueue(skipping skip: Int, generation gen: Int) {
        var skip = skip
        let last = cycle.count - 1
        for (index, buffer) in cycle.enumerated() {
            let length = Int(buffer.frameLength)
            if skip >= length && index != last {
                skip -= length
                continue
            }
            var piece = buffer
            if skip > 0 {
                // Joining part way through a piece: stay silent until the next one.
                piece = makeBuffer(frames: max(1, length - skip), tones: [])
                skip = 0
            }
            if index == last {
                player.scheduleBuffer(piece, completionCallbackType: .dataConsumed) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.isRunning, self.generation == gen else { return }
                        self.enqueue(skipping: 0, generation: gen)
                    }
                }
            } else {
                player.scheduleBuffer(piece)
            }
        }
    }

    // MARK: - Building the cycle

    private typealias Tone = (frequency: Double, duration: Double, gain: Float)
    private let click: Tone = (1200, 0.06, 0.95)
    private let startCue: Tone = (1760, 0.30, 0.40)
    private let endCue: Tone = (440, 0.45, 0.80)
    private let countdownCue: Tone = (880, 0.12, 0.80)

    private func buildCycle() {
        let second = Int(sampleRate)
        let beat = max(1, Int((sampleRate * 60 / Double(settings.cadence)).rounded()))
        let onFrames = max(beat, Int(settings.onMinutes * 60 * sampleRate))
        let offFrames = Int(settings.offMinutes * 60 * sampleRate)
        var pieces: [AVAudioPCMBuffer] = []
        let plainBeat = makeBuffer(frames: beat, tones: [click])

        if offFrames <= 0 {
            // Continuous: a whole number of beats, looped.
            let count = max(1, Int((Double(onFrames) / Double(beat)).rounded()))
            pieces = Array(repeating: plainBeat, count: count)
            cycle = pieces
            isContinuous = true
            onSeconds = Double(count * beat) / sampleRate
            cycleSeconds = onSeconds
            return
        }

        // Run part: beats from the first frame, the last one trimmed so the part is exactly on time.
        let count = max(1, Int((Double(onFrames - 220) / Double(beat)).rounded(.up)))
        for index in 0..<count {
            let frames = index == count - 1 ? onFrames - (count - 1) * beat : beat
            if index == 0 {
                pieces.append(makeBuffer(frames: frames, tones: [click, startCue]))
            } else if frames == beat {
                pieces.append(plainBeat)
            } else {
                pieces.append(makeBuffer(frames: frames, tones: [click]))
            }
        }

        // Rest part: a low tone, silence, then three beeps in the last three seconds.
        var remaining = offFrames
        let endFrames = min(second, remaining)
        pieces.append(makeBuffer(frames: endFrames, tones: [endCue]))
        remaining -= endFrames
        let countdown = remaining >= 3 * second ? 3 : 0
        var silence = remaining - countdown * second
        if silence >= second {
            let quiet = makeBuffer(frames: second, tones: [])
            pieces.append(contentsOf: Array(repeating: quiet, count: silence / second))
            silence %= second
        }
        if silence > 0 {
            pieces.append(makeBuffer(frames: silence, tones: []))
        }
        if countdown > 0 {
            let beep = makeBuffer(frames: second, tones: [countdownCue])
            pieces.append(contentsOf: Array(repeating: beep, count: countdown))
        }

        cycle = pieces
        isContinuous = false
        onSeconds = Double(onFrames) / sampleRate
        cycleSeconds = Double(onFrames + offFrames) / sampleRate
    }

    private func makeBuffer(frames: Int, tones: [Tone]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = buffer.floatChannelData![0]
        for i in 0..<frames { samples[i] = 0 }
        for tone in tones {
            let length = min(frames, Int(tone.duration * sampleRate))
            guard length > 0 else { continue }
            let step = 2 * Double.pi * tone.frequency / sampleRate
            for i in 0..<length {
                let attack = min(1, Double(i) / 40)
                let decay = exp(-5 * Double(i) / Double(length))
                samples[i] += tone.gain * Float(attack * decay * sin(step * Double(i)))
            }
        }
        return buffer
    }

    // MARK: - Recovery

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw),
              type == .ended else { return }
        // A phone call or alarm ended: pick the round back up where the clock says it is.
        resync()
    }

    private func resync() {
        guard isRunning else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            let keepStart = startDate
            try begin(at: position())
            startDate = keepStart
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: Error) {
        stop()
        errorMessage = "The sound could not start. \(error.localizedDescription)"
    }
}
