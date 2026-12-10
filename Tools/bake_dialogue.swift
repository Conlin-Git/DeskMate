import Foundation

@main enum BakeDialogue {
    struct Group: Decodable { let lines: [String] }
    static func main() throws {
        let catalog = URL(fileURLWithPath:CommandLine.arguments[1])
        let output = URL(fileURLWithPath:CommandLine.arguments[2])
        let fm = FileManager.default
        try fm.createDirectory(at:output,withIntermediateDirectories:true)
        let groups = try JSONDecoder().decode([Group].self,from:Data(contentsOf:catalog))
        var scores = [String:TextScore]()
        for line in groups.flatMap(\.lines) {
            scores[DialogueText.key(line)] = TextScore(DialogueText.body(line))
        }
        // Remove generated recordings left in an incremental build.
        for url in try fm.contentsOfDirectory(at:output,includingPropertiesForKeys:nil) where url.pathExtension == "aiff" {
            try fm.removeItem(at:url)
        }
        try JSONEncoder().encode(scores).write(to:output.appendingPathComponent("scores.json"),options:.atomic)
        print("内置台词：\(scores.count) 条文字时间轴")
    }
}
