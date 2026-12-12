import Foundation

/// Small VT screen for hosting Pi' own curses model picker. No model inventory is reimplemented.
public struct TerminalScreen {
    public let columns: Int
    public let rows: Int
    public private(set) var cells: [[String]]
    private var x = 0, y = 0, savedX = 0, savedY = 0
    private var state = 0
    private var parameters = ""
    private var utf8 = Data()
    public init(columns: Int = 108, rows: Int = 28) {
        self.columns = columns; self.rows = rows
        cells = Array(repeating: Array(repeating: " ", count: columns), count: rows)
    }
    public var text: String { cells.map { $0.joined() }.joined(separator: "\n") }
    public mutating func consume(_ data: Data) {
        for byte in data {
            if state == 3 { if byte == 7 { state = 0 } else if byte == 27 { state = 4 }; continue }
            if state == 4 { state = byte == 92 ? 0 : 3; continue }
            if state == 1 {
                state = 0
                if byte == 91 { state = 2; parameters = "" }
                else if byte == 93 { state = 3 }
                else if byte == 55 { savedX = x; savedY = y }
                else if byte == 56 { x = savedX; y = savedY }
                else if byte == 99 { clear() }
                else if byte == 40 || byte == 41 { state = 5 }
                continue
            }
            if state == 5 { state = 0; continue }
            if state == 2 {
                if (64...126).contains(byte) { control(byte); state = 0 }
                else { parameters.append(Character(UnicodeScalar(byte))) }
                continue
            }
            if byte == 27 { state = 1; continue }
            switch byte {
            case 0, 7: continue
            case 8: x = max(0, x - 1)
            case 9: x = min(columns - 1, (x / 8 + 1) * 8)
            case 10, 11, 12: down()
            case 13: x = 0
            case 32...126: put(String(UnicodeScalar(byte)))
            default:
                if byte >= 128 {
                    utf8.append(byte)
                    if let value = String(data: utf8, encoding: .utf8) { put(value); utf8.removeAll(keepingCapacity: true) }
                    else if utf8.count > 4 { utf8.removeAll(keepingCapacity: true) }
                }
            }
        }
    }
    private mutating func clear() { cells = Array(repeating: Array(repeating: " ", count: columns), count: rows); x = 0; y = 0 }
    private mutating func down() {
        y += 1
        if y >= rows { cells.removeFirst(); cells.append(Array(repeating: " ", count: columns)); y = rows - 1 }
    }
    private mutating func put(_ value: String) {
        if x >= columns { x = 0; down() }
        let scalar = value.unicodeScalars.first?.value ?? 0
        let wide = scalar >= 0x1100 && (scalar <= 0x115f || (0x2e80...0xa4cf).contains(scalar) || (0xac00...0xd7af).contains(scalar) || (0xf900...0xfaff).contains(scalar) || scalar >= 0x1f300)
        cells[y][x] = value
        x += 1
        if wide, x < columns { cells[y][x] = ""; x += 1 }
    }
    private mutating func control(_ final: UInt8) {
        let privateMode = parameters.hasPrefix("?")
        let p = parameters.trimmingCharacters(in: CharacterSet(charactersIn: "?=>")).split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let n = max(1, p.first ?? 1)
        switch final {
        case 65: y = max(0, y - n)
        case 66: y = min(rows - 1, y + n)
        case 67: x = min(columns - 1, x + n)
        case 68: x = max(0, x - n)
        case 69: y = min(rows - 1, y + n); x = 0
        case 70: y = max(0, y - n); x = 0
        case 71, 96: x = min(columns - 1, n - 1)
        case 100: y = min(rows - 1, n - 1)
        case 72, 102: y = min(rows - 1, max(0, (p.first ?? 1) - 1)); x = min(columns - 1, max(0, (p.count > 1 ? p[1] : 1) - 1))
        case 74:
            if p.first == 2 || p.first == 3 { clear() }
            else if p.first == 1 {
                for row in 0..<y { cells[row] = Array(repeating: " ", count: columns) }
                for col in 0...min(x, columns - 1) { cells[y][col] = " " }
            } else {
                for col in min(x, columns - 1)..<columns { cells[y][col] = " " }
                if y + 1 < rows { for row in (y + 1)..<rows { cells[row] = Array(repeating: " ", count: columns) } }
            }
        case 75:
            let range = p.first == 2 ? 0..<columns : p.first == 1 ? 0..<min(x + 1, columns) : min(x, columns - 1)..<columns
            for col in range { cells[y][col] = " " }
        case 80:
            for _ in 0..<min(n, columns - min(x, columns - 1)) { cells[y].remove(at: min(x, columns - 1)); cells[y].append(" ") }
        case 88:
            for col in min(x, columns - 1)..<min(columns, x + n) { cells[y][col] = " " }
        case 83: for _ in 0..<min(n, rows) { cells.removeFirst(); cells.append(Array(repeating: " ", count: columns)) }
        case 84: for _ in 0..<min(n, rows) { cells.removeLast(); cells.insert(Array(repeating: " ", count: columns), at: 0) }
        case 115: savedX = x; savedY = y
        case 117: x = savedX; y = savedY
        case 104: if privateMode && p.contains(1049) { clear() }
        default: break // SGR, mode and scroll-region controls have no semantic model-selection content.
        }
    }
}
