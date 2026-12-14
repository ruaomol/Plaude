import CoreFoundation
import CoreServices
import Foundation

/// Read-only utilities backed by Foundation and the installed macOS dictionaries.
enum PiriUtilities {
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func handle(_ args: [String: Any], valid: () -> Bool, now: Date = .now) -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "请求已取消。", ok: false) }
        do {
            switch args["action"] as? String {
            case "calculate":
                guard let expression = text("expression", in: args) else { throw Issue("请提供算式。") }
                var parser = try Arithmetic(expression)
                let result = try parser.evaluate()
                let card = PiriReplyCard.Calculation(kind: .arithmetic, input: expression,
                                                     output: NSDecimalNumber(decimal: result).stringValue)
                return .init(text: card.equation, replyCard: .calculation(card))
            case "convert_units":
                guard let number = args["value"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite, let from = text("from_unit", in: args),
                      let to = text("to_unit", in: args) else { throw Issue("请提供数值、原单位和目标单位。") }
                let card = try convert(number.doubleValue, from: from, to: to)
                return .init(text: card.equation, replyCard: .calculation(card))
            case "world_time":
                let card = try clock(zone: text("timezone", in: args), at: text("at", in: args), now: now)
                return .init(text: card.text, replyCard: .worldTime(card))
            case "define":
                guard let term = text("term", in: args), term.utf16.count <= 120,
                      !term.contains(where: \.isNewline) else { throw Issue("请输入要查的单词或短语。") }
                let range = CFRange(location: 0, length: term.utf16.count)
                guard let definition = DCSCopyTextDefinition(nil, term as CFString, range)?.takeRetainedValue() else {
                    throw Issue("在当前启用的 macOS 词典中找不到「\(term)」。")
                }
                let card = PiriDefinitionReply(term: term, definition: String((definition as String).prefix(3_000)))
                return .init(text: card.text, replyCard: .definition(card))
            default:
                throw Issue("请选择计算、单位换算、查询时间或词典。")
            }
        } catch let issue as Issue {
            return .init(text: issue.message, ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private static func text(_ key: String, in args: [String: Any]) -> String? {
        let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    private struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    private static func clock(zone: String?, at: String?, now: Date) throws -> PiriWorldTimeReply {
        let timeZone: TimeZone
        if let zone, zone.caseInsensitiveCompare("local") != .orderedSame {
            guard zone.utf8.count <= 100, zone.contains("/") || ["UTC", "GMT"].contains(zone.uppercased()),
                  let named = TimeZone(identifier: zone) ?? TimeZone(identifier: zone.uppercased()) else {
                throw Issue("请用 IANA 时区，如 Asia/Shanghai 或 America/New_York。")
            }
            timeZone = named
        } else {
            timeZone = .current
        }
        let instant: Date
        if let at {
            let syntax = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$"#
            guard at.utf8.count <= 40, at.range(of: syntax, options: .regularExpression) != nil else {
                throw Issue("请提供带时差的 ISO 8601 日期时间，例如 2026-12-05T18:00:00+08:00。")
            }
            let parser = DateFormatter()
            parser.locale = posix
            parser.calendar = Calendar(identifier: .gregorian)
            parser.isLenient = false
            parser.dateFormat = at.contains(".") ? "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX" : "yyyy-MM-dd'T'HH:mm:ssXXXXX"
            if let parsed = parser.date(from: at) {
                instant = parsed
            } else {
                throw Issue("日期、时间或时差无效。")
            }
        } else {
            instant = now
        }
        return PiriWorldTimeReply(instant: instant, timeZone: timeZone, isConversion: at != nil)
    }

    private static let units: [String: Dimension] = {
        let groups: [(Dimension, [String])] = [
            (UnitLength.millimeters, ["毫米"]), (UnitLength.centimeters, ["厘米", "公分"]),
            (UnitLength.meters, ["米", "meter", "metre"]), (UnitLength.kilometers, ["公里", "千米"]),
            (UnitLength.inches, ["英寸", "inch"]), (UnitLength.feet, ["英尺", "foot", "feet"]),
            (UnitLength.yards, ["码", "yard"]), (UnitLength.miles, ["英里", "mile"]),
            (UnitLength.nauticalMiles, ["海里", "nmi", "nautical mile"]),
            (UnitMass.milligrams, ["毫克"]), (UnitMass.grams, ["克", "gram"]),
            (UnitMass.kilograms, ["公斤", "千克", "kilogram"]), (UnitMass.metricTons, ["公吨", "吨", "tonne"]),
            (UnitMass.ounces, ["盎司", "ounce"]), (UnitMass.pounds, ["磅", "pound", "lbs"]),
            (UnitTemperature.celsius, ["c", "摄氏", "摄氏度", "celsius"]),
            (UnitTemperature.fahrenheit, ["f", "华氏", "华氏度", "fahrenheit"]),
            (UnitTemperature.kelvin, ["开尔文", "kelvin"]),
            (UnitSpeed.kilometersPerHour, ["公里/小时", "千米/小时", "kph"]),
            (UnitSpeed.metersPerSecond, ["米/秒"]), (UnitSpeed.milesPerHour, ["英里/小时", "mph"]),
            (UnitSpeed.knots, ["节", "knot"]),
            (UnitVolume.milliliters, ["毫升"]), (UnitVolume.liters, ["升", "liter", "litre"]),
            (UnitVolume.gallons, ["美制加仑", "us gal", "us gallon"]),
            (UnitVolume.imperialGallons, ["英制加仑", "uk gal", "imperial gallon"]),
            (UnitVolume.fluidOunces, ["美制液盎司", "us fl oz"]),
            (UnitVolume.imperialFluidOunces, ["英制液盎司", "uk fl oz"]),
            (UnitArea.squareMeters, ["平方米", "m2", "sq m"]),
            (UnitArea.squareKilometers, ["平方公里", "km2", "sq km"]),
            (UnitArea.squareFeet, ["平方英尺", "ft2", "sq ft"]),
            (UnitArea.hectares, ["公顷", "hectare"]), (UnitArea.acres, ["英亩", "acre"]),
            (UnitDuration.milliseconds, ["毫秒"]), (UnitDuration.seconds, ["秒", "second", "sec"]),
            (UnitDuration.minutes, ["分钟", "minute"]), (UnitDuration.hours, ["小时", "hour", "hr"]),
            (UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), ["天", "day"])
        ]
        return groups.reduce(into: [:]) { byName, group in
            for name in [group.0.symbol] + group.1 { byName[normalizeUnit(name)] = group.0 }
        }
    }()

    /// The case of the last letter distinguishes bits and bytes in storage symbols.
    private static let storageSymbols: [String: Dimension] = [
        "b": UnitInformationStorage.bits, "B": UnitInformationStorage.bytes,
        "kb": UnitInformationStorage.kilobits, "kB": UnitInformationStorage.kilobytes, "KB": UnitInformationStorage.kilobytes,
        "Mb": UnitInformationStorage.megabits, "MB": UnitInformationStorage.megabytes,
        "Gb": UnitInformationStorage.gigabits, "GB": UnitInformationStorage.gigabytes,
        "Kib": UnitInformationStorage.kibibits, "KiB": UnitInformationStorage.kibibytes,
        "Mib": UnitInformationStorage.mebibits, "MiB": UnitInformationStorage.mebibytes,
        "Gib": UnitInformationStorage.gibibits, "GiB": UnitInformationStorage.gibibytes
    ]

    private static let storageNames: [String: Dimension] = [
        "比特": UnitInformationStorage.bits, "bit": UnitInformationStorage.bits,
        "字节": UnitInformationStorage.bytes, "byte": UnitInformationStorage.bytes,
        "千字节": UnitInformationStorage.kilobytes, "kilobyte": UnitInformationStorage.kilobytes,
        "兆字节": UnitInformationStorage.megabytes, "megabyte": UnitInformationStorage.megabytes,
        "千兆字节": UnitInformationStorage.gigabytes, "gigabyte": UnitInformationStorage.gigabytes,
        "megabit": UnitInformationStorage.megabits, "gigabit": UnitInformationStorage.gigabits
    ]

    private static func normalizeUnit(_ name: String) -> String {
        name.folding(options: [.widthInsensitive, .caseInsensitive], locale: posix)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func unit(_ name: String) -> Dimension? {
        let normalized = normalizeUnit(name)
        let symbol = name.folding(options: [.widthInsensitive], locale: posix)
        return storageSymbols[symbol] ?? storageNames[normalized] ?? units[normalized]
    }

    private static func convert(_ value: Double, from: String, to: String) throws -> PiriReplyCard.Calculation {
        guard let source = unit(from), let target = unit(to) else {
            throw Issue("找不到指定单位。请给出单位符号或名称，例如 cm、in、公斤或华氏度。")
        }
        guard type(of: source) == type(of: target) else { throw Issue("这两个单位衡量不同的量，无法直接换算。") }
        let base = source.converter.baseUnitValue(fromValue: value)
        let converted = target.converter.value(fromBaseUnitValue: base)
        guard converted.isFinite else { throw Issue("换算结果超出数值范围。") }
        return .init(kind: .conversion, input: "\(format(value)) \(source.symbol)",
                     output: "\(format(converted)) \(target.symbol)")
    }

    private static func format(_ value: Double) -> String {
        if value == 0 { return "0" }
        return String(format: "%.12g", locale: posix, value)
    }

    /// Small recursive-descent grammar for decimal arithmetic. Expressions and nesting are bounded.
    private struct Arithmetic {
        private let input: [Character]
        private var index = 0

        init(_ expression: String) throws {
            let normalized = expression.folding(options: [.widthInsensitive], locale: posix)
            guard normalized.utf8.count <= 256 else { throw Issue("这条算式超过 256 个字节。") }
            let equivalents: [Character: Character] = ["×": "*", "÷": "/", "−": "-", "⋅": "*"]
            input = normalized.map { equivalents[$0] ?? $0 }
        }

        mutating func evaluate() throws -> Decimal {
            let value = try sum(depth: 0)
            guard peek() == nil else { throw Issue("算式中有未识别的内容。") }
            return value
        }

        private mutating func peek() -> Character? {
            while index < input.count && input[index].isWhitespace { index += 1 }
            return index < input.count ? input[index] : nil
        }

        private mutating func sum(depth: Int) throws -> Decimal {
            var value = try product(depth: depth)
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                let right = try product(depth: depth)
                value = try Self.apply(op, value, right)
            }
            return value
        }

        private mutating func product(depth: Int) throws -> Decimal {
            var value = try prefix(depth: depth)
            while let op = peek(), op == "*" || op == "/" {
                index += 1
                let right = try prefix(depth: depth)
                value = try Self.apply(op, value, right)
            }
            return value
        }

        private mutating func prefix(depth: Int) throws -> Decimal {
            guard depth <= 20 else { throw Issue("算式嵌套太深。") }
            if let op = peek(), op == "+" || op == "-" {
                index += 1
                let value = try prefix(depth: depth + 1)
                return op == "-" ? -value : value
            }
            var base = try atom(depth: depth)
            if peek() == "%" {
                index += 1
                base = try Self.apply("/", base, 100)
            }
            if peek() == "^" {
                index += 1
                return try Self.power(base, prefix(depth: depth + 1))
            }
            return base
        }

        private mutating func atom(depth: Int) throws -> Decimal {
            if peek() == "(" {
                index += 1
                let value = try sum(depth: depth + 1)
                guard peek() == ")" else { throw Issue("算式缺少右括号。") }
                index += 1
                return value
            }
            let start = index
            var digits = 0
            var sawPoint = false
            while index < input.count {
                let character = input[index]
                if character.isASCII && character.isNumber { digits += 1 }
                else if character == ".", !sawPoint { sawPoint = true }
                else { break }
                index += 1
            }
            guard (1...38).contains(digits),
                  let value = Decimal(string: String(input[start..<index]), locale: posix), !value.isNaN else {
                throw Issue("请输入有效数字，单个数字最多 38 位。")
            }
            return value
        }

        private static func apply(_ op: Character, _ a: Decimal, _ b: Decimal) throws -> Decimal {
            var left = a
            var right = b
            var result = Decimal()
            let status: Decimal.CalculationError
            switch op {
            case "+": status = NSDecimalAdd(&result, &left, &right, .plain)
            case "-": status = NSDecimalSubtract(&result, &left, &right, .plain)
            case "*": status = NSDecimalMultiply(&result, &left, &right, .plain)
            case "/": status = NSDecimalDivide(&result, &left, &right, .plain)
            default: throw Issue("算式中有未识别的运算符。")
            }
            return try checked(result, status)
        }

        private static func power(_ base: Decimal, _ exponent: Decimal) throws -> Decimal {
            guard (-100...100).contains(exponent), exponent == Decimal(NSDecimalNumber(decimal: exponent).intValue) else {
                throw Issue("乘方指数必须是 −100 到 100 之间的整数。")
            }
            let integer = NSDecimalNumber(decimal: exponent).intValue
            guard base != 0 || integer > 0 else {
                throw Issue("零的零次幂和负次幂未定义。")
            }
            var value = base
            var result = Decimal()
            let status = NSDecimalPower(&result, &value, abs(integer), .plain)
            let raised = try checked(result, status)
            return integer < 0 ? try apply("/", 1, raised) : raised
        }

        private static func checked(_ value: Decimal, _ status: Decimal.CalculationError) throws -> Decimal {
            if status == .divideByZero { throw Issue("除数不能为零。") }
            guard !value.isNaN, status == .noError || status == .lossOfPrecision else {
                throw Issue("计算结果超出数值范围。")
            }
            return value
        }
    }

    static func selfTest() throws {
        func assertResult(_ args: [String: Any], _ expected: String) throws {
            let result = handle(args, valid: { true })
            guard result.ok, result.text.hasSuffix(expected) else {
                throw Issue("本地工具自检失败，预期 \(expected)，得到 \(result.text)")
            }
        }
        try assertResult(["action": "calculate", "expression": "１８％ × 225"], "= 40.5")
        try assertResult(["action": "calculate", "expression": "7 - (2^3) + 4 / 8"], "= -0.5")
        try assertResult(["action": "calculate", "expression": "2^3^2"], "= 512")
        try assertResult(["action": "calculate", "expression": "-2^2 + 2^-3"], "= -3.875")
        try assertResult(["action": "convert_units", "value": 1, "from_unit": "in", "to_unit": "cm"], "= 2.54 cm")
        try assertResult(["action": "convert_units", "value": -40, "from_unit": "°C", "to_unit": "°F"], "= -40 °F")
        try assertResult(["action": "convert_units", "value": 8, "from_unit": "Mb", "to_unit": "MB"], "= 1 MB")
        try assertResult(["action": "world_time", "timezone": "America/New_York", "at": "2026-07-01T00:00:00Z"],
                         "2026-06-30 20:00:00 -04:00")
        try assertResult(["action": "world_time", "timezone": "America/New_York", "at": "2026-01-01T00:00:00Z"],
                         "2025-12-31 19:00:00 -05:00")

        let tooDeep = String(repeating: "(", count: 22) + "1" + String(repeating: ")", count: 22)
        for expression in ["1/0", "2 3", "2^2.5", "(2+3", "1; sleep", tooDeep] {
            guard !handle(["action": "calculate", "expression": expression], valid: { true }).ok else {
                throw Issue("本地工具自检未拒绝无效算式 \(expression)")
            }
        }
        guard !handle(["action": "convert_units", "value": 1, "from_unit": "cm", "to_unit": "kg"], valid: { true }).ok,
              !handle(["action": "convert_units", "value": true, "from_unit": "in", "to_unit": "cm"], valid: { true }).ok,
              !handle(["action": "world_time", "timezone": "CST"], valid: { true }).ok,
              !handle(["action": "world_time", "timezone": "UTC", "at": "2026-02-30T00:00:00Z"], valid: { true }).ok,
              !handle(["action": "world_time", "timezone": "UTC", "at": "2026-01-01T00:00:00Zextra"], valid: { true }).ok else {
            throw Issue("本地工具自检未拒绝无效的换算或时区。")
        }
    }
}
