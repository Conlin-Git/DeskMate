import AppKit
import AVFoundation

final class VoiceLine: NSObject, NSSpeechSynthesizerDelegate {
    private let synth: NSSpeechSynthesizer?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aiff")
    private var ready: ((URL?) -> Void)?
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
    func render(_ text: String, ready: @escaping (URL?) -> Void) {
        self.ready = ready
        if synth?.startSpeaking(text,to:url) != true { finish(false) }
    }
    func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finished: Bool) {
        finish(finished)
    }
    private func finish(_ finished: Bool) {
        let callback = ready
        ready = nil
        callback?(finished ? url : nil)
    }
    func cancel() { ready = nil; synth?.stopSpeaking() }
    deinit { try? FileManager.default.removeItem(at:url) }
}

final class PetSpeech {
    enum Source: Equatable { case task(String), welcome, chat, click, hourly }
    static let taskIntro = "叮，你的待办到啦！"
    private struct Line {
        let text: String, source: Source, key: String?
        var audible: Bool
    }
    private let directory: URL
    private let scores: [String:TextScore]
    private var queue = [Line]()
    private var current: Line?, voice: VoiceLine?, player: AVAudioPlayer?
    private var score = TextScore(""), start = 0.0, renderDeadline = 0.0
    private var waiting = false, didStart = false, previousCount = -1
    private(set) var opening = 0.0
    var progressed: ((Source,String)->Void)?
    var completed: ((Source)->Void)?
    var unavailable: (()->Void)?

    init(resources: URL = Bundle.main.resourceURL ?? Bundle.main.bundleURL) {
        directory = resources.appendingPathComponent("Dialogue")
        scores = (try? JSONDecoder().decode([String:TextScore].self,from:Data(contentsOf:directory.appendingPathComponent("scores.json")))) ?? [:]
    }
    func enqueue(_ text: String, from source: Source, key: String? = nil, audible: Bool) {
        queue.append(Line(text:text,source:source,key:key,audible:audible))
        startNext()
    }
    func cancel(where matches: (Source) -> Bool) {
        queue.removeAll { matches($0.source) }
        if let current, matches(current.source) { reset(); startNext() }
    }
    func mute() {
        for i in queue.indices { queue[i].audible = false }
        current?.audible = false
        player?.stop(); player = nil
        voice?.cancel(); voice = nil
        if waiting { start = max(start,ProcessInfo.processInfo.systemUptime); waiting = false }
    }
    private func reset() {
        player?.stop(); player = nil
        voice?.cancel(); voice = nil
        current = nil; waiting = false; didStart = false; opening = 0; previousCount = -1
    }
    private func startNext() {
        guard current == nil, !queue.isEmpty else { return }
        let line = queue.removeFirst()
        current = line
        let now = ProcessInfo.processInfo.systemUptime
        start = now
        score = line.key.flatMap { scores[$0] } ?? TextScore(line.text)
        guard line.audible else { return }
        if let key = line.key,
           let recorded = try? AVAudioPlayer(contentsOf:directory.appendingPathComponent(key+".aiff")) {
            player = recorded; recorded.prepareToPlay()
            return
        }
        // Free-form tasks and missing bundled voices use local synthesis. A
        // late/cancelled render cannot restart an interrupted performance.
        let synth = VoiceLine()
        voice = synth; waiting = true; renderDeadline = now+3
        synth.render(line.text) { [weak self, weak synth] url in
            DispatchQueue.main.async {
                guard let self, let synth, self.voice === synth, self.waiting else { return }
                self.waiting = false
                self.start = max(self.start,ProcessInfo.processInfo.systemUptime)
                if let url, let audio = try? AVAudioPlayer(contentsOf:url), audio.duration > 0 {
                    self.score = TextScore(line.text,duration:audio.duration)
                    self.player = audio; audio.prepareToPlay()
                } else { self.unavailable?() }
            }
        }
    }
    func tick(at now: Double) {
        guard let line = current else { return }
        if waiting {
            guard now >= renderDeadline else { return }
            voice?.cancel(); voice=nil; waiting=false; start=now; unavailable?()
        }
        guard now >= start else { return }
        if !didStart {
            didStart = true; start = now
            if let player, !player.play() { self.player=nil; unavailable?() }
        }
        let elapsed = now-start
        let frame = score.frame(at:elapsed)
        opening = frame.opening
        if frame.count != previousCount {
            previousCount = frame.count
            progressed?(line.source,String(line.text.prefix(frame.count)))
        }
        if elapsed >= score.duration {
            reset()
            completed?(line.source)
            startNext()
        }
    }
}
