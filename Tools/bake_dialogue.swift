// Render built-in lines once. System Mandarin is optional on development Macs:
// missing clips use the same text score and the runtime voice fallback.
import Foundation
import AVFoundation

@main enum BakeDialogue {
    struct Group: Decodable { let lines: [String] }
    static func main() throws {
        let catalog = URL(fileURLWithPath:CommandLine.arguments[1])
        let output = URL(fileURLWithPath:CommandLine.arguments[2])
        let fm = FileManager.default
        try fm.createDirectory(at:output,withIntermediateDirectories:true)
        let groups = try JSONDecoder().decode([Group].self,from:Data(contentsOf:catalog))
        var scores = [String:TextScore](), wanted = Set<String>()
        var voiceAvailable = true, audioCount = 0
        for full in groups.flatMap(\.lines) {
            let line = DialogueText.body(full), key = DialogueText.key(full)
            let name = key+".aiff", file = output.appendingPathComponent(name)
            wanted.insert(name)
            func duration() -> Double? {
                guard let audio = try? AVAudioFile(forReading:file), audio.length>0 else { return nil }
                return Double(audio.length)/audio.processingFormat.sampleRate
            }
            var seconds = fm.fileExists(atPath:file.path) ? duration() : nil
            if seconds == nil && voiceAvailable {
                let say = Process()
                say.executableURL = URL(fileURLWithPath:"/usr/bin/say")
                say.arguments = ["-v","Tingting","-o",file.path,line]
                try say.run(); say.waitUntilExit()
                seconds = duration()
                if seconds == nil { try? fm.removeItem(at:file); voiceAvailable = false }
            }
            if seconds != nil { audioCount += 1 }
            scores[key] = TextScore(line,duration:seconds)
        }
        for url in try fm.contentsOfDirectory(at:output,includingPropertiesForKeys:nil) where url.pathExtension == "aiff" && !wanted.contains(url.lastPathComponent) {
            let stem = url.deletingPathExtension().lastPathComponent
            if stem.count == 24 && stem.allSatisfy(\.isHexDigit) { try fm.removeItem(at:url) }
        }
        try JSONEncoder().encode(scores).write(to:output.appendingPathComponent("scores.json"),options:.atomic)
        print("内置台词：\(scores.count) 条文字时间轴，\(audioCount) 条本地朗读")
    }
}
