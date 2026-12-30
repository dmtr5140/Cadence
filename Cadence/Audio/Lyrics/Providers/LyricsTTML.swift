//
//  LyricsTTML.swift
//  Cadence
//
//  Apple-style TTML — the format Better Lyrics, lrc.red and Unison answer with.
//  Every <p> is a line, every <span> inside it a syllable, a span marked
//  ttm:role="x-bg" holds backing vocals, and a second <p> per line carries the
//  translation (same itunes:key, or the same begin time).
//

import Foundation

enum LyricsTTML {
    /// Parses a TTML document into timed lines. Never throws: a broken document
    /// gives back whatever was read before the error.
    static func parse(_ xml: String) -> [LyricLine] {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return [] }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        _ = parser.parse()
        return reader.result()
    }

    /// "12.5", "12.5s", "0:12.500" and "1:02:03.400" → seconds.
    static func seconds(_ raw: String?) -> TimeInterval? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasSuffix("s") { text.removeLast() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var value: TimeInterval = 0
        for part in parts {
            guard let number = Double(part.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
            value = value * 60 + number
        }
        return value >= 0 ? value : nil
    }
}

// MARK: - Reading

private final class Reader: NSObject, XMLParserDelegate {
    /// A <p> being read, or a finished one.
    private struct Line {
        var key: String?
        var agent: String?
        var begin: TimeInterval?
        var end: TimeInterval?
        var isTranslation = false
        var words: [LyricWord] = []
        /// Text that sits outside any timed span: the spaces between syllables.
        var loose = ""
        var backgroundWords: [LyricWord] = []
        var backgroundLoose = ""

        var text: String {
            words.isEmpty
                ? loose.trimmingCharacters(in: .whitespacesAndNewlines)
                : words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var backgroundText: String {
            backgroundWords.isEmpty
                ? backgroundLoose.trimmingCharacters(in: .whitespacesAndNewlines)
                : backgroundWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private struct SpanFrame {
        let wordIndex: Int?
        let isBackground: Bool
    }

    private var finished: [Line] = []
    private var line: Line?
    /// One entry per open <span>: whether it writes into lead or backing vocals.
    private var spans: [SpanFrame] = []
    private var translationDepth = 0
    private var backgroundDepth = 0

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "p":
            flush()
            var opened = Line()
            opened.begin = LyricsTTML.seconds(attributeDict["begin"])
            opened.end = LyricsTTML.seconds(attributeDict["end"])
            opened.key = attributeDict["key"] ?? attributeDict["itunes:key"] ?? attributeDict["id"] ?? attributeDict["xml:id"]
            opened.agent = attributeDict["agent"] ?? attributeDict["ttm:agent"]
            let role = attributeDict["role"] ?? attributeDict["ttm:role"] ?? ""
            opened.isTranslation = translationDepth > 0 || role.contains("translation")
            line = opened
            spans = []
            backgroundDepth = 0
        case "div":
            let role = attributeDict["role"] ?? attributeDict["ttm:role"] ?? ""
            if role.contains("translation") { translationDepth += 1 }
        case "span":
            guard var current = line else { return }
            let role = attributeDict["role"] ?? attributeDict["ttm:role"] ?? ""
            let entersBackground = role == "x-bg"
            if entersBackground { backgroundDepth += 1 }
            let inBackground = backgroundDepth > 0

            if let begin = LyricsTTML.seconds(attributeDict["begin"]) {
                let word = LyricWord(
                    text: "",
                    startTime: begin,
                    endTime: LyricsTTML.seconds(attributeDict["end"])
                )
                if inBackground {
                    current.backgroundWords.append(word)
                    line = current
                    spans.append(SpanFrame(wordIndex: current.backgroundWords.count - 1, isBackground: entersBackground))
                } else {
                    current.words.append(word)
                    line = current
                    spans.append(SpanFrame(wordIndex: current.words.count - 1, isBackground: false))
                }
            } else {
                // An untimed wrapper (backing vocals hang their timed spans under it).
                spans.append(SpanFrame(wordIndex: nil, isBackground: entersBackground))
            }
        case "br":
            append(" ")
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "p":
            flush()
        case "div":
            if translationDepth > 0 { translationDepth -= 1 }
        case "span":
            if let popped = spans.popLast(), popped.isBackground, backgroundDepth > 0 {
                backgroundDepth -= 1
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        append(String(decoding: CDATABlock, as: UTF8.self))
    }

    // MARK: Pieces

    private func append(_ text: String) {
        guard !text.isEmpty, var current = line else { return }
        let inBackground = backgroundDepth > 0
        if inBackground {
            if let index = spans.last?.wordIndex, current.backgroundWords.indices.contains(index) {
                current.backgroundWords[index].text += text
            } else if !current.backgroundWords.isEmpty {
                current.backgroundWords[current.backgroundWords.count - 1].text += text
            } else {
                current.backgroundLoose += text
            }
        } else {
            if let index = spans.last?.wordIndex, current.words.indices.contains(index) {
                current.words[index].text += text
            } else if !current.words.isEmpty {
                // A space between two syllables belongs to the syllable before it,
                // so the line keeps its spacing without extra runs.
                current.words[current.words.count - 1].text += text
            } else {
                current.loose += text
            }
        }
        line = current
    }

    private func flush() {
        guard var current = line else { return }
        line = nil
        spans = []
        backgroundDepth = 0
        Self.trimWords(&current.words)
        Self.trimWords(&current.backgroundWords)
        guard !current.text.isEmpty || !current.backgroundText.isEmpty else { return }
        finished.append(current)
    }

    private static func trimWords(_ words: inout [LyricWord]) {
        words.removeAll { $0.text.isEmpty }
        guard !words.isEmpty else { return }
        words[0].text = String(words[0].text.drop(while: \.isWhitespace))
        let last = words.count - 1
        while let character = words[last].text.last, character.isWhitespace {
            words[last].text.removeLast()
        }
        words.removeAll { $0.text.isEmpty }
    }

    // MARK: Result

    func result() -> [LyricLine] {
        flush()
        let originals = finished.filter { !$0.isTranslation }
        let translations = finished.filter { $0.isTranslation }

        var byKey: [String: String] = [:]
        var byBegin: [TimeInterval: String] = [:]
        for translation in translations where !translation.text.isEmpty {
            if let key = translation.key { byKey[key] = translation.text }
            if let begin = translation.begin { byBegin[begin] = translation.text }
        }
        // Some documents list translations in line order without keys or times.
        let positional = translations.count == originals.count ? translations : []

        // First agent is the lead voice (leading); secondary agents align opposite (trailing).
        let distinctAgents = originals.compactMap(\.agent).reduce(into: [String]()) { acc, agent in
            if !acc.contains(agent) { acc.append(agent) }
        }
        let primaryAgent = distinctAgents.first

        return originals.enumerated().compactMap { offset, original -> LyricLine? in
            let text = original.text
            guard !text.isEmpty else { return nil }
            var translation = original.key.flatMap { byKey[$0] } ?? original.begin.flatMap { byBegin[$0] }
            if translation == nil, positional.indices.contains(offset) {
                let candidate = positional[offset].text
                translation = candidate.isEmpty ? nil : candidate
            }
            let bgText = original.backgroundText
            let background: LyricBackground? = bgText.isEmpty ? nil : LyricBackground(
                text: bgText,
                startTime: original.backgroundWords.first?.startTime ?? original.begin,
                words: original.backgroundWords.isEmpty ? nil : original.backgroundWords
            )
            let isOpposite = distinctAgents.count > 1 && original.agent != nil && original.agent != primaryAgent
            return LyricLine(
                text: text,
                startTime: original.begin,
                words: original.words.isEmpty ? nil : original.words,
                translation: translation == text ? nil : translation,
                background: background,
                isOppositeVoice: isOpposite
            )
        }
    }
}
