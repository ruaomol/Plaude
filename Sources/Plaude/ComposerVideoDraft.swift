import Foundation

/// A local view of the native draft. The store and the send path still own the
/// original string. Only spans represented by a video card are elided.
struct ComposerVideoDraft {
    private struct Gap {
        let source: NSRange
        let position: Int
    }
    private static let separator: Character = "\t"

    let raw: String
    let visible: String
    private let gaps: [Gap]
    private let links: [NSRange]

    init(_ raw: String) {
        self.raw = raw
        let links = VideoLink.inText(raw).flatMap { $0.ranges(in: raw) }.sorted { $0.location < $1.location }
        self.links = links
        if links.isEmpty {
            visible = raw
            gaps = []
            return
        }

        let source = raw as NSString
        let whitespace = CharacterSet.whitespacesAndNewlines
        var surroundings = [String]()
        var cursor = 0
        for link in links {
            surroundings.append(source.substring(with: NSRange(location: cursor, length: link.location - cursor)))
            cursor = NSMaxRange(link)
        }
        surroundings.append(source.substring(from: cursor))
        let authorIndices = surroundings.indices.filter { surroundings[$0].rangeOfCharacter(from: whitespace.inverted) != nil }
        let firstText = authorIndices.first
        let lastText = authorIndices.last
        var ranges: [NSRange] = []
        for (index, link) in links.enumerated() {
            let before = surroundings[index]
            let after = surroundings[index + 1]
            let left = before.reversed().prefix(while: \.isWhitespace)
            let right = after.prefix(while: \.isWhitespace)
            let atStart = firstText.map { index < $0 } ?? true
            let atEnd = lastText.map { index >= $0 } ?? true
            var dropLeft = 0
            var dropRight = 0
            if left.first == Self.separator || right.first == Self.separator {
                dropLeft = left.first == Self.separator ? 1 : 0
                dropRight = right.first == Self.separator ? 1 : 0
            } else if atStart {
                dropLeft = left.reduce(0) { $0 + String($1).utf16.count }
                dropRight = right.utf16.count
            } else if atEnd {
                dropLeft = left.first.map { String($0).utf16.count } ?? 0
                dropRight = right.utf16.count
            } else if let before = left.first, let after = right.first {
                if after.isNewline && !before.isNewline { dropLeft = String(before).utf16.count }
                else { dropRight = String(after).utf16.count }
            } else if let before = left.first, let next = after.first, next.isPunctuation {
                // Keep sentence punctuation attached to the preceding prose.
                dropLeft = String(before).utf16.count
            }
            let interval = NSRange(location: link.location - dropLeft, length: link.length + dropLeft + dropRight)
            if let previous = ranges.last, NSMaxRange(previous) >= interval.location {
                ranges[ranges.count - 1] = NSUnionRange(previous, interval)
            } else {
                ranges.append(interval)
            }
        }

        var text = ""
        var layout: [Gap] = []
        cursor = 0
        var removed = 0
        for range in ranges {
            text += source.substring(with: NSRange(location: cursor, length: range.location - cursor))
            layout.append(Gap(source: range, position: range.location - removed))
            cursor = NSMaxRange(range)
            removed += range.length
        }
        text += source.substring(from: cursor)
        visible = text
        gaps = layout
    }

    /// Remove a card along with its hidden separators while keeping any
    /// neighboring cards and the whitespace still visible in the editor.
    func removalRanges(for link: VideoLink) -> [NSRange] {
        let selected = Set(link.ranges(in: raw))
        guard !selected.isEmpty else { return [] }
        var ranges: [NSRange] = []
        var offset = 0
        for gap in gaps {
            let lower = offset
            while offset < links.count, links[offset].location < NSMaxRange(gap.source) { offset += 1 }
            var cursor = lower
            while cursor < offset {
                guard selected.contains(links[cursor]) else { cursor += 1; continue }
                let start = cursor
                repeat { cursor += 1 } while cursor < offset && selected.contains(links[cursor])
                if start == lower, cursor == offset {
                    ranges.append(gap.source)
                    continue
                }
                // Keep one delimiter at the edge of a surviving URL.
                let from = cursor == offset ? NSMaxRange(links[start - 1]) : links[start].location
                let to = cursor == offset ? NSMaxRange(links[cursor - 1]) : links[cursor].location
                ranges.append(NSRange(location: from, length: to - from))
            }
        }
        return ranges
    }

    /// Translate an AppKit edit of the visible text to an exact source edit.
    /// Cards inside a selection remain attached until their own remove action.
    func edit(to visibleText: String, replacing range: NSRange?) -> (text: String, range: NSRange, caret: Int?)? {
        guard visibleText != visible else { return nil }
        let edit = replacement(in: visibleText, range: range)
        let start = sourceIndex(edit.range.location, afterGap: false)
        let end = sourceIndex(NSMaxRange(edit.range), afterGap: true)
        let rawRange = NSRange(location: start, length: end - start)
        let source = raw as NSString
        let before = source.substring(to: start)
        let after = source.substring(from: end)
        if gaps.isEmpty {
            let next = Self(visibleText)
            let caret = next.visibleIndex(edit.range.location + edit.text.utf16.count)
            return (visibleText, rawRange, caret)
        }

        // Reinsert the original tokens at the collapsed edit boundary. Literal
        // tabs serve as delimiters and are elided by the same projection.
        let crossed = links.filter { $0.location >= start && NSMaxRange($0) <= end }
        let separator = String(Self.separator)
        var inserted = ""
        for link in crossed {
            if !before.isEmpty || !inserted.isEmpty { inserted += separator }
            inserted += source.substring(with: link)
        }
        if !inserted.isEmpty && (!edit.text.isEmpty || !after.isEmpty) {
            inserted += separator
        }
        inserted += edit.text
        let caret = start + inserted.utf16.count
        let text = before + inserted + after
        let next = Self(text)
        return (text, rawRange, next.visibleIndex(caret))
    }

    private func sourceIndex(_ visibleIndex: Int, afterGap: Bool) -> Int {
        visibleIndex + gaps.reduce(0) { removed, gap in
            removed + (gap.position < visibleIndex || afterGap && gap.position == visibleIndex ? gap.source.length : 0)
        }
    }

    private func visibleIndex(_ sourceIndex: Int) -> Int {
        sourceIndex - gaps.reduce(0) { removed, gap in
            removed + max(0, min(gap.source.length, sourceIndex - gap.source.location))
        }
    }

    private func replacement(in new: String, range: NSRange?) -> (text: String, range: NSRange) {
        let old = visible as NSString
        let next = new as NSString
        if let range, Range(range, in: visible) != nil,
           range.location <= old.length, range.length <= old.length - range.location {
            let length = next.length - old.length + range.length
            let prefix = NSRange(location: 0, length: range.location)
            if length >= 0, range.location + length <= next.length,
               old.substring(with: prefix) == next.substring(with: prefix),
               old.substring(from: NSMaxRange(range)) == next.substring(from: range.location + length) {
                return (next.substring(with: NSRange(location: range.location, length: length)), range)
            }
        }
        var oldStart = visible.startIndex, newStart = new.startIndex
        var oldEnd = visible.endIndex, newEnd = new.endIndex
        while oldStart < oldEnd, newStart < newEnd, visible[oldStart] == new[newStart] {
            visible.formIndex(after: &oldStart)
            new.formIndex(after: &newStart)
        }
        while oldStart < oldEnd, newStart < newEnd {
            let oldPrevious = visible.index(before: oldEnd), newPrevious = new.index(before: newEnd)
            guard visible[oldPrevious] == new[newPrevious] else { break }
            oldEnd = oldPrevious
            newEnd = newPrevious
        }
        return (String(new[newStart..<newEnd]), NSRange(oldStart..<oldEnd, in: visible))
    }
}
