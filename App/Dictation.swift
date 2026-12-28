import AVFoundation
import Speech

// Speaking a note instead of typing it. Recognition runs on this Mac only: the request is refused, not sent
// to Apple, when that isn't possible. No audio is saved. The microphone is on only between Speak and Stop.

class Dictation {
    enum State: Equatable { case off, starting, listening, problem(String) }
    /// All on the main thread.
    var onText: ((String) -> Void)?
    var onState: ((State) -> Void)?
    private(set) var state = State.off { didSet { if state != oldValue { onState?(state) } } }
    var isOn: Bool { state == .starting || state == .listening }

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var spoken = SpokenText()
    private var quiet: Timer?, limit: Timer?
    private var observer: NSObjectProtocol?
    private var run = 0   // anything that arrives for an earlier run is ignored
    static let quietAfter = 4.0, longest = 60.0

    func set(_ s: State) { state = s }   // also used by tests

    func start() {
        guard !isOn else { return }
        cancel()
        run += 1
        let mine = run
        state = .starting
        SFSpeechRecognizer.requestAuthorization { speech in
            guard speech == .authorized else {
                DispatchQueue.main.async { [weak self] in self?.fail(mine, "Allow Sidekick in System Settings → Privacy & Security → Speech Recognition") }
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if mic { self.listen(mine) } else { self.fail(mine, "Allow Sidekick in System Settings → Privacy & Security → Microphone") }
                }
            }
        }
    }

    private func fail(_ mine: Int, _ why: String) {
        guard mine == run else { return }
        cancel()
        state = .problem(why)
    }

    /// Your own language when this Mac can do it offline, else US English.
    private static func offlineRecognizer() -> SFSpeechRecognizer? {
        [SFSpeechRecognizer(), SFSpeechRecognizer(locale: Locale(identifier: "en-US"))].compactMap { $0 }
            .first { $0.supportsOnDeviceRecognition && $0.isAvailable }
    }

    private func listen(_ mine: Int) {
        guard mine == run, state == .starting else { return }   // closed while macOS was asking
        guard let rec = Self.offlineRecognizer() else {
            fail(mine, "Offline speech isn't ready. Turn on Dictation in System Settings → Keyboard")
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true   // never sent to Apple
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(macOS 13, *) { req.addsPunctuation = true }
        let eng = AVAudioEngine()
        let format = eng.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { fail(mine, "No microphone found"); return }
        eng.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
        engine = eng; request = req; recognizer = rec
        do { try eng.start() } catch { fail(mine, "The microphone couldn't be started"); return }
        spoken = SpokenText()
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, mine == self.run else { return }
                if let result {
                    self.spoken.update(result.bestTranscription.formattedString, segmentDone: result.speechRecognitionMetadata != nil)
                    if !self.spoken.text.isEmpty { self.onText?(self.spoken.text) }
                    if self.state == .listening { self.restartQuiet() }
                }
                if result?.isFinal == true || error != nil {
                    let heard = !self.spoken.text.isEmpty
                    self.cancel()
                    if !heard { self.state = .problem("Didn't catch that. Click Speak to try again") }
                }
            }
        }
        // The microphone changed (headphones connected, say): stop rather than listen to the wrong one.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: eng, queue: .main) { [weak self] _ in
            if mine == self?.run { self?.finish() }
        }
        limit = Self.after(Self.longest) { [weak self] in self?.finish() }
        state = .listening
    }

    private func restartQuiet() {
        quiet?.invalidate()
        quiet = Self.after(Self.quietAfter) { [weak self] in self?.finish() }
    }

    /// A timer that also runs while a menu is open or a button is held, so the microphone always goes off on time.
    private static func after(_ seconds: Double, _ work: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: seconds, repeats: false) { _ in work() }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    private func microphoneOff() {
        quiet?.invalidate(); limit?.invalidate()
        quiet = nil; limit = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Microphone off at once; the last words said may still arrive.
    func finish() {
        guard state == .listening else { cancel(); return }
        microphoneOff()
        request?.endAudio()
        state = .off
        let mine = run
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if mine == self?.run { self?.cancel() } }
    }

    /// Microphone off, and nothing more arrives.
    func cancel() {
        run += 1
        microphoneOff()
        task?.cancel()
        task = nil; request = nil; recognizer = nil
        state = .off
    }
}
