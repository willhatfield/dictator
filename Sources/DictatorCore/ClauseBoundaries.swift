import Foundation

/// Only repair missing stops before a credible independent clause. A pause
/// on its own cannot prove a sentence ended, even if it lasts several seconds.
enum ClauseBoundaries {
    private static let linkers = Set("""
        to on at in as for from by after before then and but or nor so yet not if though while unless because since
        where when what how why who that which whatever whose until of about like into with without through during
        it's this the a an every our his her their these those your my me tell says said ask asked know think see
        believe wondering hope imagine remember sure whether thought something reason way need want right
        thinking feel feeling assume guess realize agree understanding understand recall hoping decided expect
        noticed heard suggested realized hoping worried saw means saying told wondering forgot later called
        say phrase word words quoting quote sentence expression example use using write writing read reading type typing
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let heads = Set("i we my our the can could would please i'm we're i've we'd i'd".split(separator: " ").map(String.init))
    private static let sentenceStart = #"^(?:(?:we|i) (?:also |now |still |really |just )?(?:would like|wanted|want|need|have|plan|can|should|will|expect|think|believe|recommend|decided|finished|tested|found|changed|took|made|wrote|sent|measured|calculated|checked|started|spoke|went|noticed)|(?:i['’]m|we['’]re|i['’]ve|we['’]d|i['’]d) (?:also |still )?(?:trying|planning|going|working|like|looking|noticed|finished|been|had)|(?:the|my|our) (?:[\p{L}-]+ ){1,3}(?:is|was|has|will|should|would|are|have|were|needs?|takes?|works?|starts?|shows?|requires?|uses?|contains?)|(?:can|could|would) you|please (?:review|include|make|use|check|ensure|confirm|send|keep|create|add|update|build|read|test|write|explain|find|list|look|provide|implement))\b"#
    private static let strongStart = #"^(?:i (?:also |would like you to|need you to|want you to)|we also |please |(?:can|could|would) you )"#
    private static let question = #"^(?:(?:can|could|would) (?:you|we)|would it be possible|is there (?:any |a )?chance)\b"#
    private static let mailIntroduction = #"^(?:(?:i am|i['’]m|we are|we['’]re) (?:currently (?:a|an|working|studying|enrolled)|writing to|reaching out to|following up on)|(?:i|we) (?:would like to|was wondering (?:if|whether)|wanted to (?:ask|follow up|thank|let you know)))\b"#
    private static let mailRequest = #"^(?:would it be possible (?:to|for|if)|is there (?:any |a )?chance (?:we|you|i|of|that)|(?:could|can|would) (?:you|we) (?:please |possibly )?(?:meet|discuss|confirm|send|schedule|arrange|let|review|move|check|go|provide|reschedule)|please (?:let me know|confirm|review|send|find|see|check|reach out|feel free)|let me know (?:if|whether|what|when|how)|thank you (?:again |very much |so much )?for (?:considering|taking the time|reviewing|your help|your time))\b"#

    static func split(_ input: String, pauses: PauseIndex, style: WritingStyle = .general) -> [String] {
        let mail = style == .email
        guard input.utf8.count >= (mail ? 45 : 80), !input.contains("“"), !input.contains("\""),
              !input.contains("://"), !input.contains("("), !input.contains("[") else { return [input] }
        let parts = input.split(whereSeparator: \.isWhitespace)
        let long = parts.count >= 16 && (parts.count >= 45 || !pauses.isEmpty)
        guard long || (mail && parts.count >= 10) else { return [input] }
        var output = [String]()
        var start = input.startIndex
        var startWord = 0
        for i in 7..<(parts.count - 2) where i - startWord >= 7 {
            let token = parts[i].lowercased().replacingOccurrences(of: "’", with: "'")
            guard heads.contains(token) || (mail && ["is", "let", "thank"].contains(token)) else { continue }
            let preceding = parts[i-1].lowercased()
            let previous = preceding.trimmingCharacters(in: .punctuationCharacters)
            guard !previous.isEmpty, !linkers.contains(previous),
                  preceding.last.map({ $0.isLetter || $0.isNumber || ",;".contains($0) }) == true else { continue }
            let position = parts[i].startIndex
            let right = String(input[position...].prefix(95))
            let request = mail && (right.hasCleanupMatch(mailRequest) || right.hasCleanupMatch(mailIntroduction))
            guard request || (long && parts.count - i >= 5 && right.hasCleanupMatch(sentenceStart)) else { continue }
            let left = String(input[start..<position].suffix(70))
            let pause = pauses.gap(left, right)
            let length = i - startWord
            let strong = right.hasCleanupMatch(strongStart)
            guard request || pause >= 1250 || (pause >= 650 && strong) ||
                    (strong && length >= 15) ||
                    (length >= 30 && (preceding.hasSuffix(";") || preceding.hasSuffix(","))) ||
                    (length >= 48 && parts.count - i >= 10) else { continue }
            let clause = String(input[start..<position]).trimmedForCleanup
            output.append(finish(clause))
            start = position
            startWord = i
        }
        guard !output.isEmpty else { return [input] }
        let end = String(input[start...]).trimmedForCleanup
        var final = end.prefix(1).uppercased() + end.dropFirst()
        if final.hasSuffix("."), !final.hasSuffix(".."), final.hasCleanupMatch(question) {
            final.removeLast()
            final += "?"
        }
        output.append(final)
        return output
    }

    private static func finish(_ clause: String) -> String {
        var clean = clause
        if clean.last == "," || clean.last == ";" { clean.removeLast() }
        let stop = clean.hasCleanupMatch(question) ? "?" : "."
        return clean.prefix(1).uppercased() + String(clean.dropFirst()) + stop
    }
}
