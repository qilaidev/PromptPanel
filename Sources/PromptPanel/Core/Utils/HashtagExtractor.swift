import Foundation

/// 从手动输入的速记文本里提取 `#标签`。主窗口速记与快捷面板共用，保证两处结果一致。
///
/// 只移除标签本身，其余字符（缩进、连续空格、空行）原样保留。
/// 剪贴板内容不要经过这里：代码里的 `#include`、`#!/bin/zsh`、颜色值都会被误当成标签删掉。
enum HashtagExtractor {
    private static let trailingPunctuation = CharacterSet(charactersIn: ",，、;；")

    static func extract(from text: String) -> (text: String, tags: [String]) {
        var tags: [String] = []
        var lines: [String] = []

        for line in text.components(separatedBy: .newlines) {
            var output = ""
            var removedAny = false
            var index = line.startIndex
            while index < line.endIndex {
                let character = line[index]
                let isTokenStart = output.last?.isWhitespace ?? true
                if isTokenStart, character == "#" || character == "＃" {
                    let end = line[index...].firstIndex(where: \.isWhitespace) ?? line.endIndex
                    let body = line[line.index(after: index)..<end].trimmingCharacters(in: trailingPunctuation)
                    if !body.isEmpty, !body.hasPrefix("#"), !body.hasPrefix("＃") {
                        tags.append(body)
                        removedAny = true
                        // 标签前后各有空白时只保留前面那段，避免留下双空格。
                        index = line[end...].firstIndex(where: { !$0.isWhitespace }) ?? line.endIndex
                        continue
                    }
                    output += line[index..<end]
                    index = end
                    continue
                }
                output.append(character)
                index = line.index(after: index)
            }
            if removedAny {
                while output.last?.isWhitespace == true { output.removeLast() }
                if output.isEmpty { continue }
            }
            lines.append(output)
        }

        let cleaned = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, Entry.normalizeTags(tags))
    }
}
