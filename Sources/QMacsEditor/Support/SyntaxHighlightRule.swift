import AppKit

/// One regex pass. Matches are in document order and use NSTextStorage's UTF-16 offsets.
struct SyntaxHighlightRule {
    let regex: NSRegularExpression
    let color: NSColor
    var matches: [NSRange]

    /// Restart at the last unaffected match. Once a later match realigns, the remaining
    /// input and regex search position are identical to the previous pass.
    mutating func update(in text: String, edit: NSRange, replacementLength: Int, newLength: Int,
                         dirty: inout NSRange) {
        let delta = replacementLength - edit.length
        let oldLength = newLength - delta
        // The rules use word/line boundaries and CSS looks ahead by one character.
        // Two UTF-16 units on either side also cover CRLF and supplementary scalars.
        let stableBefore = max(0, edit.location - 2)
        let stableAfter = min(oldLength, NSMaxRange(edit) + 2)
        let first = lowerBound { NSMaxRange($0) >= stableBefore }
        let start = first == 0 ? 0 : NSMaxRange(matches[first - 1])
        var candidate = lowerBound { $0.location >= stableAfter }
        var resume = matches.count
        var changed: [NSRange] = []
        regex.enumerateMatches(in: text, options: [.withoutAnchoringBounds, .withTransparentBounds],
                               range: NSRange(location: start, length: newLength - start)) { [matches] match, _, stop in
            guard let range = match?.range else { return }
            if range.location >= stableAfter + delta {
                let oldLocation = range.location - delta
                while candidate < matches.count && matches[candidate].location < oldLocation { candidate += 1 }
                if candidate < matches.count && matches[candidate] == NSRange(location: oldLocation, length: range.length) {
                    resume = candidate
                    stop.pointee = true
                    return
                }
            }
            changed.append(range)
        }

        for range in matches[first..<resume] {
            let start = range.location < edit.location ? range.location : max(edit.location, range.location + delta)
            let end = NSMaxRange(range) <= edit.location ? NSMaxRange(range) : max(edit.location + replacementLength, NSMaxRange(range) + delta)
            dirty = NSUnionRange(dirty, NSRange(location: start, length: max(0, end - start)))
        }
        for range in changed { dirty = NSUnionRange(dirty, range) }
        if delta != 0 {
            for i in resume..<matches.count { matches[i].location += delta }
        }
        matches.replaceSubrange(first..<resume, with: changed)
    }

    func forEachMatch(intersecting dirty: NSRange, _ body: (NSRange) -> Void) {
        var index = lowerBound { NSMaxRange($0) > dirty.location }
        while index < matches.count && matches[index].location < NSMaxRange(dirty) {
            let overlap = NSIntersectionRange(matches[index], dirty)
            if overlap.length > 0 { body(overlap) }
            index += 1
        }
    }

    private func lowerBound(_ predicate: (NSRange) -> Bool) -> Int {
        var lo = 0
        var hi = matches.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if predicate(matches[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}
