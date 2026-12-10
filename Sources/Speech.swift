import AppKit
import AVFoundation

// Render each line with the system Mandarin voice. Playback and animation use
// the same recording, including the speaker's pauses and punctuation.
final class SpeechRecording {
    let url: URL
    private let levels: [Double]
    private let step: Double
    init(url: URL) throws {
        self.url = url
        let file = try AVAudioFile(forReading:url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(max(1,format.sampleRate / 40))
        step = Double(frames) / format.sampleRate
        guard let buffer = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:frames) else {
            throw PetError("无法读取语音")
        }
        var samples = [Double]()
        while file.framePosition < file.length {
            try file.read(into:buffer,frameCount:frames)
            guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { break }
            var energy = 0.0
            for i in 0..<Int(buffer.frameLength) { energy += Double(channel[i])*Double(channel[i]) }
            let rms = sqrt(energy / Double(buffer.frameLength))
            samples.append(min(1,max(0,(20*log10(max(rms,0.00001))+49)/35)))
        }
        guard !samples.isEmpty else { throw PetError("语音为空") }
        levels = samples
    }
    func opening(at time: Double) -> Double {
        let index = Int(time / step)
        guard time >= 0, levels.indices.contains(index) else { return 0 }
        return (levels[max(0,index-1)] + 2*levels[index] + levels[min(index+1,levels.count-1)]) / 4
    }
}

final class VoiceLine: NSObject, NSSpeechSynthesizerDelegate {
    private let synth: NSSpeechSynthesizer?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aiff")
    private var ready: ((SpeechRecording?) -> Void)?
    override init() {
        let voice = NSSpeechSynthesizer.availableVoices.first { id in
            let locale = NSSpeechSynthesizer.attributes(forVoice:id)[.localeIdentifier] as? String
            return locale == "zh_CN" && id.rawValue.localizedCaseInsensitiveContains("tingting")
        } ?? NSSpeechSynthesizer.availableVoices.first { id in
            let locale = NSSpeechSynthesizer.attributes(forVoice:id)[.localeIdentifier] as? String
            return locale == "zh_CN"
        }
        synth = voice.flatMap { NSSpeechSynthesizer(voice:$0) }
        super.init()
        synth?.delegate = self
    }
    func render(_ text: String, ready: @escaping (SpeechRecording?) -> Void) {
        self.ready = ready
        if synth?.startSpeaking(text,to:url) != true { finish(false) }
    }
    func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finished: Bool) {
        finish(finished)
    }
    private func finish(_ finished: Bool) {
        let callback = ready
        ready = nil
        callback?(finished ? try? SpeechRecording(url:url) : nil)
    }
    func cancel() { ready = nil; synth?.stopSpeaking() }
    deinit { try? FileManager.default.removeItem(at:url) }
}

final class PetSpeech: NSObject, AVAudioPlayerDelegate {
    enum Source: Equatable { case task(String), welcome, chat }
    private struct Line { let source: Source, text: String }
    private var queue = [Line]()
    private var current: Line?
    private var rendering: VoiceLine?
    private var player: AVAudioPlayer?
    private var recording: SpeechRecording?
    var unavailable: (() -> Void)?
    var opening: Double {
        guard let player, player.isPlaying else { return 0 }
        return recording?.opening(at:player.currentTime) ?? 0
    }
    func enqueue(_ text: String, from source: Source) {
        queue.append(Line(source:source,text:text))
        if current == nil { startNext() }
    }
    func cancel(where matches: (Source) -> Bool) {
        queue.removeAll { matches($0.source) }
        if let current, matches(current.source) { endLine() }
    }
    private func endLine() {
        current = nil
        player?.stop()
        player = nil
        recording = nil
        rendering?.cancel()
        rendering = nil
        startNext()
    }
    private func startNext() {
        guard current == nil, !queue.isEmpty else { return }
        let line = queue.removeFirst()
        current = line
        let voice = VoiceLine()
        rendering = voice
        voice.render(line.text) { [weak self, weak voice] clip in
            DispatchQueue.main.async {
                guard let self, let voice, self.rendering === voice else { return }
                if let clip, let player = try? AVAudioPlayer(contentsOf:clip.url) {
                    self.recording = clip
                    self.player = player
                    player.delegate = self
                    if player.play() { return }
                }
                self.unavailable?()
                self.endLine()
            }
        }
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if self.player === player { endLine() }
    }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if self.player === player { endLine() }
    }
}
