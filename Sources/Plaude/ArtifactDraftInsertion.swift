import Foundation

/// Ownership of one automatically inserted instruction span in an existing
/// composer. The draft itself remains the only source of text. Image and motion
/// selections share this span; text the user writes around it stays untouched.
struct ArtifactDraftInsertion: Equatable {
    private(set) var range: NSRange
    private var ownsSeparator: Bool

    static func replacing(_ text: String, with prompt: String, previous: Self?) -> (text: String, insertion: Self) {
        if let previous, let owned = Range(previous.range, in: text) {
            let inserted = prompt + (previous.ownsSeparator ? "\n" : "")
            var updated = text; updated.replaceSubrange(owned, with: inserted)
            return (updated, Self(range: NSRange(location: previous.range.location, length: inserted.utf16.count), ownsSeparator: previous.ownsSeparator))
        }
        let separator = !text.isEmpty
        let inserted = prompt + (separator ? "\n" : "")
        return (inserted + text, Self(range: NSRange(location: 0, length: inserted.utf16.count), ownsSeparator: separator))
    }

    /// Queue/admission normalization removes known whitespace at both ends;
    /// that is two edits, not a wholesale manual rewrite of the instructions.
    func followingTrim(of text: String) -> Self? {
        guard Range(range, in: text) != nil,
              let first = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted),
              let last = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: .backwards) else { return nil }
        let kept = NSRange(first.lowerBound..<last.upperBound, in: text)
        let owned = NSIntersectionRange(range, kept)
        guard owned.length > 0 else { return nil }
        return Self(range: NSRange(location: owned.location - kept.location, length: owned.length),
                    ownsSeparator: ownsSeparator && NSMaxRange(range) <= NSMaxRange(kept))
    }

    /// Native text editors publish the whole string, including IME and Unicode
    /// edits. Track the changed span rather than searching the text for a title,
    /// prompt, marker or a copy that the user may have pasted elsewhere.
    func followingEdit(from old: String, to new: String) -> Self? {
        guard !new.isEmpty, Range(range, in: old) != nil else { return nil }
        guard old != new else { return self }
        let before = Array(old.utf16), after = Array(new.utf16)
        let growth = after.count - before.count
        if growth > 0 {
            // Repeated first/last characters must not drag newly authored text
            // into the automatic span. Prefer exact, outside-boundary insertions.
            if new.hasPrefix(old) { return self }
            if new.hasSuffix(old) {
                return Self(range: NSRange(location: range.location + growth, length: range.length), ownsSeparator: ownsSeparator)
            }
            for boundary in [range.location, NSMaxRange(range)] {
                if Array(after[..<boundary]) == Array(before[..<boundary]),
                   Array(after[(boundary + growth)...]) == Array(before[boundary...]) {
                    return followingReplacement(range: NSRange(location: boundary, length: 0), insertedUTF16Length: growth, from: old, to: new)
                }
            }
        }
        var prefix = 0, suffix = 0
        while prefix < min(before.count, after.count), before[prefix] == after[prefix] { prefix += 1 }
        while suffix < min(before.count - prefix, after.count - prefix),
              before[before.count - suffix - 1] == after[after.count - suffix - 1] { suffix += 1 }
        return followingReplacement(range: NSRange(location: prefix, length: before.count - prefix - suffix),
                                    insertedUTF16Length: after.count - prefix - suffix, from: old, to: new)
    }

    /// Exact AppKit editing intent distinguishes Select All + replacement from
    /// editing part of a template even when their text shares punctuation.
    func followingReplacement(range edit: NSRange, insertedUTF16Length added: Int, from old: String, to new: String) -> Self? {
        guard !new.isEmpty, Range(range, in: old) != nil, Range(edit, in: old) != nil,
              added >= 0, new.utf16.count == old.utf16.count - edit.length + added else { return nil }
        let prefix = edit.location, end = NSMaxRange(edit)
        let delta = added - edit.length, lower = range.location, upper = NSMaxRange(range)
        let updated: NSRange
        if end <= lower { // An insertion exactly at the start belongs to the user.
            updated = NSRange(location: lower + delta, length: range.length)
        } else if prefix >= upper { // Same for input immediately after the template.
            updated = range
        } else if prefix <= lower, end >= upper {
            // Replacing/deleting the entire automatic span is an explicit user rewrite.
            return nil
        } else if prefix >= lower, end <= upper {
            updated = NSRange(location: lower, length: range.length + delta)
        } else if prefix < lower {
            let start = prefix + added
            updated = NSRange(location: start, length: upper + delta - start)
        } else {
            updated = NSRange(location: lower, length: prefix - lower)
        }
        guard updated.location >= 0, updated.length > 0, Range(updated, in: new) != nil else { return nil }
        return Self(range: updated, ownsSeparator: ownsSeparator)
    }
}
