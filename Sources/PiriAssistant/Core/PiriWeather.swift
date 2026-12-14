import CoreFoundation
import CoreLocation
import Foundation
import MapKit

/// City lookup and forecasts use structured responses. "Here" uses a one-time macOS location fix.
/// Geocoding combines Open-Meteo with native Apple MapKit (`MKGeocodingRequest`) fallback, and forecasts
/// fail over from Open-Meteo to MET Norway (`api.met.no`) if transient cross-border network issues occur.
@MainActor
enum PiriWeather {
    private static let openMeteoSource = "来源：Open-Meteo（https://open-meteo.com/）"
    private static let metNorwaySource = "来源：MET Norway（https://api.met.no/）"
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6.5
        configuration.timeoutIntervalForResource = 11
        return URLSession(configuration: configuration)
    }()

    /// Unambiguous Chinese speech-recognition homophones that are not real city names themselves.
    nonisolated private static let spokenCityAliases: [String: String] = [
        "义务": "义乌", "义屋": "义乌", "一乌": "义乌", "宜乌": "义乌",
        "株州": "株洲", "苏洲": "苏州", "杭洲": "杭州", "温洲": "温州",
        "常洲": "常州", "湖洲": "湖州", "台洲": "台州", "衢洲": "衢州",
        "沧洲": "沧州", "锦洲": "锦州"
    ]

    nonisolated private static let tokyoNames: Set<String> = [
        "东京", "東京", "东京都", "東京都", "东京市", "東京市", "tokyo", "tokyo-to", "tokyo metropolis"
    ]
    nonisolated private static let japanNames: Set<String> = ["日本", "日本国", "japan", "jp", "jpn"]

    nonisolated private static let chineseProvinces: [(hanzi: String, latin: [String])] = [
        ("北京", ["beijing", "peking"]), ("天津", ["tianjin"]), ("上海", ["shanghai"]), ("重庆", ["chongqing"]),
        ("河北", ["hebei"]), ("山西", ["shanxi"]), ("辽宁", ["liaoning"]), ("吉林", ["jilin"]),
        ("黑龙江", ["heilongjiang"]), ("江苏", ["jiangsu"]), ("浙江", ["zhejiang"]), ("安徽", ["anhui"]),
        ("福建", ["fujian"]), ("江西", ["jiangxi"]), ("山东", ["shandong"]), ("河南", ["henan"]),
        ("湖北", ["hubei"]), ("湖南", ["hunan"]), ("广东", ["guangdong", "canton"]), ("海南", ["hainan"]),
        ("四川", ["sichuan"]), ("贵州", ["guizhou"]), ("云南", ["yunnan"]), ("陕西", ["shaanxi"]),
        ("甘肃", ["gansu"]), ("青海", ["qinghai"]), ("台湾", ["taiwan"]), ("臺灣", ["taiwan"]),
        ("内蒙古", ["innermongolia", "neimenggu"]), ("广西", ["guangxi"]), ("西藏", ["tibet", "xizang"]),
        ("宁夏", ["ningxia"]), ("新疆", ["xinjiang"]), ("香港", ["hongkong", "hk"]), ("澳门", ["macau", "macao", "aomen"]),
        ("澳門", ["macau", "macao", "aomen"])
    ]

    struct NormalizedPlaceQuery: Equatable, Sendable {
        let coreCity: String
        let region: String?
        let searchVariants: [String]
        let country: String?
    }

    static func lookup(_ args: [String: Any], valid: () -> Bool) async -> PiToolResult {
        do {
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            let offset = try integer("day_offset", in: args, range: 0...14) ?? 0
            let days = try integer("days", in: args, range: 1...7) ?? 1
            let hour = try integer("hour", in: args, range: 0...23)
            guard offset + days <= 16 else { throw Issue("目前可查未来十六天内的预报。") }
            let place: Place
            if let city = text("city", args), !city.isEmpty {
                place = try await resolve(city, country: text("country", args), region: text("region", args), valid: valid)
            } else {
                guard text("country", args) == nil, text("region", args) == nil else { throw Issue("请提供城市名。") }
                let coordinate = try await PiriWeatherLocation().locate()
                place = Place(name: "当前位置", latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
            guard valid(), !Task.isCancelled else { throw CancellationError() }

            do {
                return try await lookupOpenMeteo(place: place, offset: offset, days: days, hour: hour, valid: valid)
            } catch let issue as Issue {
                throw issue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard valid(), !Task.isCancelled, offset + days <= 9 else { throw error }
                return try await lookupMetNorway(place: place, offset: offset, days: days, hour: hour, valid: valid)
            }
        } catch is CancellationError {
            return .init(text: "请求已取消。", ok: false)
        } catch let issue as Issue {
            return .init(text: issue.message, ok: false)
        } catch {
            return .init(text: "暂时取不到气象数据，请稍后再试。", ok: false)
        }
    }

    // MARK: - Open-Meteo & MET Norway Forecast Providers

    private static func lookupOpenMeteo(place: Place, offset: Int, days: Int, hour: Int?,
                                        valid: () -> Bool) async throws -> PiToolResult {
        var query: [URLQueryItem] = [
            .init(name: "latitude", value: rounded(place.latitude)),
            .init(name: "longitude", value: rounded(place.longitude)),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: String(offset + days)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max")
        ]
        if hour != nil {
            query.append(.init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"))
        }
        let weather: Forecast = try await loadWithRetry("api.open-meteo.com", "/v1/forecast", query, valid: valid)
        guard valid(), !Task.isCancelled else { throw CancellationError() }

        var lines = [place.label + "（" + weather.timezone + "）"]
        var currentConditions: PiriReplyCard.Weather.Conditions?
        var forecast: [PiriReplyCard.Weather.Forecast] = []
        if offset == 0, hour == nil, let current = weather.current {
            lines.append("截至 \(current.time)  \(condition(current.weatherCode))，\(value(current.temperature2m, "°C"))，体感 \(value(current.apparentTemperature, "°C"))，湿度 \(value(current.relativeHumidity2m, "%"))，风速 \(value(current.windSpeed10m, " km/h"))")
            currentConditions = .init(title: condition(current.weatherCode), symbol: symbol(current.weatherCode),
                                      temperature: current.temperature2m)
        }
        for index in offset..<(offset + days) {
            guard let day = weather.daily.time[safe: index] else { throw Issue("气象服务未返回所请求日期的预报。") }
            let low = weather.daily.temperature2mMin[safe: index] ?? nil
            let high = weather.daily.temperature2mMax[safe: index] ?? nil
            let rain = weather.daily.precipitationProbabilityMax[safe: index] ?? nil
            let code = weather.daily.weatherCode[safe: index] ?? nil
            lines.append("\(day)  \(condition(code))，\(value(low, "°C")) 至 \(value(high, "°C"))，最高降水概率 \(value(rain, "%"))")
            if let hour {
                let time = day + "T" + String(format: "%02d:00", hour)
                guard let hourly = weather.hourly, let hIndex = hourly.time.firstIndex(of: time)
                else { throw Issue("气象服务未返回 \(day) 该小时的数据。") }
                lines.append("\(time)  \(condition(hourly.weatherCode[safe: hIndex] ?? nil))，\(value(hourly.temperature2m[safe: hIndex] ?? nil, "°C"))，降水概率 \(value(hourly.precipitationProbability[safe: hIndex] ?? nil, "%"))")
                let hCode = hourly.weatherCode[safe: hIndex] ?? nil
                forecast.append(.init(time: time, title: condition(hCode), symbol: symbol(hCode),
                                      low: hourly.temperature2m[safe: hIndex] ?? nil, high: nil,
                                      rain: hourly.precipitationProbability[safe: hIndex] ?? nil))
            } else {
                forecast.append(.init(time: day, title: condition(code), symbol: symbol(code), low: low, high: high, rain: rain))
            }
        }
        lines.append(openMeteoSource)
        return .init(text: lines.joined(separator: "\n"),
                     replyCard: .weather(.init(place: place.label, current: currentConditions, forecast: forecast,
                                               locationKey: place.receiptKey)))
    }

    private static func lookupMetNorway(place: Place, offset: Int, days: Int, hour: Int?,
                                        valid: () -> Bool) async throws -> PiToolResult {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.met.no"
        components.path = "/weatherapi/locationforecast/2.0/compact"
        components.queryItems = [
            .init(name: "lat", value: rounded(place.latitude)),
            .init(name: "lon", value: rounded(place.longitude))
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("Piri/1.0 (macOS Weather Assistant)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let payload = try JSONDecoder().decode(MetNorwayForecast.self, from: data)
        guard valid(), !Task.isCancelled else { throw CancellationError() }

        let zone = place.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let isoParser = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = zone
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let minuteFormatter = DateFormatter()
        minuteFormatter.calendar = calendar
        minuteFormatter.timeZone = zone
        minuteFormatter.locale = Locale(identifier: "en_US_POSIX")
        minuteFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm"

        struct Sample {
            let date: Date
            let localHour: Int
            let temp: Double?
            let humidity: Double?
            let windKmh: Double?
            let symbolCode: String?
            let precipMm: Double?
        }

        let samples: [Sample] = payload.properties.timeseries.compactMap { entry in
            guard let date = isoParser.date(from: entry.time) ?? isoFractional.date(from: entry.time) else { return nil }
            let details = entry.data.instant.details
            let next = entry.data.next1Hours ?? entry.data.next6Hours ?? entry.data.next12Hours
            return Sample(
                date: date,
                localHour: calendar.component(.hour, from: date),
                temp: details.airTemperature,
                humidity: details.relativeHumidity,
                windKmh: details.windSpeed.map { $0 * 3.6 },
                symbolCode: next?.summary.symbolCode,
                precipMm: next?.details?.precipitationAmount
            )
        }
        guard !samples.isEmpty else { throw URLError(.cannotParseResponse) }

        var grouped: [String: [Sample]] = [:]
        for sample in samples {
            grouped[dayFormatter.string(from: sample.date), default: []].append(sample)
        }

        let todayStart = calendar.startOfDay(for: .now)
        var lines = [place.label + "（" + zone.identifier + "）"]
        var currentConditions: PiriReplyCard.Weather.Conditions?
        var forecast: [PiriReplyCard.Weather.Forecast] = []

        if offset == 0, hour == nil, let current = samples.min(by: { abs($0.date.timeIntervalSinceNow) < abs($1.date.timeIntervalSinceNow) }) {
            let cond = metCondition(current.symbolCode)
            lines.append("截至 \(minuteFormatter.string(from: current.date))  \(cond.title)，\(value(current.temp, "°C"))，湿度 \(value(current.humidity, "%"))，风速 \(value(current.windKmh, " km/h"))")
            currentConditions = .init(title: cond.title, symbol: cond.symbol, temperature: current.temp)
        }

        for index in offset..<(offset + days) {
            guard let targetDate = calendar.date(byAdding: .day, value: index, to: todayStart) else {
                throw Issue("气象服务未返回所请求日期的预报。")
            }
            let dayKey = dayFormatter.string(from: targetDate)
            guard let daySamples = grouped[dayKey], !daySamples.isEmpty else {
                throw Issue("气象服务未返回所请求日期的预报。")
            }
            let temps = daySamples.compactMap(\.temp)
            let low = temps.min()
            let high = temps.max()
            let midday = daySamples.min(by: { abs($0.localHour - 13) < abs($1.localHour - 13) }) ?? daySamples[0]
            let cond = metCondition(midday.symbolCode)
            let totalPrecip = daySamples.compactMap(\.precipMm).reduce(0, +)
            let precipNote = totalPrecip > 0.1 ? "，预计降水量 \(value(totalPrecip, " mm"))" : ""
            lines.append("\(dayKey)  \(cond.title)，\(value(low, "°C")) 至 \(value(high, "°C"))\(precipNote)")

            if let hour {
                guard let chosen = daySamples.min(by: { abs($0.localHour - hour) < abs($1.localHour - hour) }),
                      abs(chosen.localHour - hour) <= 3 else {
                    throw Issue("气象服务未返回 \(dayKey) 该小时的数据。")
                }
                let timeLabel = dayKey + "T" + String(format: "%02d:00", hour)
                let hCond = metCondition(chosen.symbolCode)
                lines.append("\(timeLabel)  \(hCond.title)，\(value(chosen.temp, "°C"))")
                forecast.append(.init(time: timeLabel, title: hCond.title, symbol: hCond.symbol,
                                      low: chosen.temp, high: nil, rain: nil))
            } else {
                forecast.append(.init(time: dayKey, title: cond.title, symbol: cond.symbol,
                                      low: low, high: high, rain: nil))
            }
        }
        lines.append(metNorwaySource)
        return .init(text: lines.joined(separator: "\n"),
                     replyCard: .weather(.init(place: place.label, current: currentConditions, forecast: forecast,
                                               locationKey: place.receiptKey)))
    }

    // MARK: - Geocoding & Place Disambiguation

    private static func resolve(_ rawCity: String, country: String?, region: String?,
                                valid: () -> Bool) async throws -> Place {
        let normalized = normalizePlaceQuery(city: rawCity, region: region, country: country)
        guard (2...100).contains(normalized.coreCity.count) || (2...100).contains(rawCity.count) else {
            throw Issue("请提供完整的城市名。")
        }
        if let country {
            guard country.count == 2, country.allSatisfy({ $0.isASCII && $0.isLetter }) else {
                throw Issue("国家代码需使用两个字母，例如 CN、JP 或 US。")
            }
        }

        let effectiveRegion = normalized.region
        var openMeteoAmbiguity: Issue?
        do {
            if let resolved = try await resolveViaOpenMeteo(
                normalized: normalized,
                country: normalized.country,
                region: effectiveRegion,
                valid: valid
            ) {
                return resolved
            }
        } catch let issue as Issue {
            // Preserve genuine multi-city ambiguity (e.g. Springfield) unless user gave a region/compound name.
            if issue.isAmbiguous { openMeteoAmbiguity = issue }
            else { throw issue }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Network error to geocoding-api.open-meteo.com -> fall through to native Apple MapKit geocoder.
        }

        if let openMeteoAmbiguity, effectiveRegion == nil {
            throw openMeteoAmbiguity
        }

        guard valid(), !Task.isCancelled else { throw CancellationError() }
        if #available(macOS 26, *), let mapKitPlace = try await resolveViaMapKit(
            rawCity: rawCity, normalized: normalized, country: normalized.country, valid: valid
        ) {
            return mapKitPlace
        }

        if let openMeteoAmbiguity { throw openMeteoAmbiguity }
        throw Issue("找不到「\(normalized.coreCity)」，请补充省州或国家。")
    }

    private static func resolveViaOpenMeteo(normalized: NormalizedPlaceQuery, country: String?,
                                            region: String?, valid: () -> Bool) async throws -> Place? {
        let host = "geocoding-api.open-meteo.com"
        let path = "/v1/search"
        let language = queryLanguage(city: normalized.coreCity, region: region)

        func baseQuery(name: String) -> [URLQueryItem] {
            var items: [URLQueryItem] = [
                .init(name: "name", value: name),
                .init(name: "count", value: "20"),
                .init(name: "language", value: language)
            ]
            if let country {
                items.append(.init(name: "countryCode", value: country.uppercased()))
            }
            return items
        }

        func scopedCities(_ response: Geocoding) -> [Place] {
            (response.results ?? []).filter { place in
                isCity(place)
                    && (country == nil || place.countryCode == country)
                    && (region.map { regionMatches($0, place: place) } ?? true)
            }
        }

        if let region {
            let cleanRegion = stripRegionSuffix(region)
            for regionVariant in uniqueNonEmpty([cleanRegion, region]) {
                let qualified = baseQuery(name: "\(normalized.coreCity), \(regionVariant)")
                let matches: Geocoding = try await loadWithRetry(host, path, qualified, valid: valid)
                let places = scopedCities(matches)
                if !places.isEmpty {
                    return try select(from: places, named: normalized.coreCity)
                }
            }
        }

        for variant in normalized.searchVariants {
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            let response: Geocoding = try await loadWithRetry(host, path, baseQuery(name: variant), valid: valid)
            let cities = scopedCities(response)
            if !cities.isEmpty { return try select(from: cities, named: normalized.coreCity) }
        }
        return nil
    }

    @available(macOS 26, *)
    private static func resolveViaMapKit(rawCity: String, normalized: NormalizedPlaceQuery,
                                         country: String?, valid: () -> Bool) async throws -> Place? {
        var queries: [String] = []
        if let region = normalized.region {
            if normalized.coreCity.unicodeScalars.contains(where: \.properties.isIdeographic)
                && region.unicodeScalars.contains(where: \.properties.isIdeographic) {
                queries.append(region + normalized.coreCity)
            }
            queries.append("\(normalized.coreCity), \(region)")
        }
        queries.append(contentsOf: normalized.searchVariants)
        if rawCity != normalized.coreCity { queries.append(rawCity) }

        for candidate in uniqueNonEmpty(queries) {
            let fullQuery = if let country, !candidate.localizedCaseInsensitiveContains(country) {
                "\(candidate), \(country.uppercased())"
            } else {
                candidate
            }
            guard valid(), !Task.isCancelled, let request = MKGeocodingRequest(addressString: fullQuery) else { continue }
            let items: [MKMapItem]? = try? await withTaskCancellationHandler {
                try await request.mapItems
            } onCancel: {
                request.cancel()
            }
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            guard let items, !items.isEmpty else { continue }
            guard let first = items.first(where: { item in
                guard !item.isCurrentLocation, CLLocationCoordinate2DIsValid(item.location.coordinate) else { return false }
                let address = item.addressRepresentations
                if let country, address?.region?.identifier != country { return false }
                guard let region = normalized.region else { return true }
                return regionMatches(region, admin1: address?.cityWithContext(.full),
                                     admin2: item.address?.fullAddress, country: address?.regionName)
            }) else { continue }
            let coord = first.location.coordinate
            let displayName = first.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosenName = (displayName?.isEmpty == false ? displayName! : normalized.coreCity)
            let contextLine = first.address?.shortAddress ?? first.address?.fullAddress.replacingOccurrences(of: "\n", with: "，")
            let admin: String? = if let region = normalized.region, canonical(region) != canonical(chosenName) {
                region
            } else if let contextLine, canonical(contextLine) != canonical(chosenName), contextLine.count <= 24 {
                contextLine
            } else {
                nil
            }
            return Place(
                name: chosenName,
                latitude: coord.latitude,
                longitude: coord.longitude,
                admin1: admin,
                admin2: nil,
                country: first.addressRepresentations?.regionName,
                population: nil,
                featureCode: "PPL",
                timezone: first.timeZone?.identifier
            )
        }
        return nil
    }

    // MARK: - Testable Normalization & Matching Helpers

    nonisolated static func normalizePlaceQuery(city rawCity: String, region rawRegion: String?,
                                               country rawCountry: String? = nil) -> NormalizedPlaceQuery {
        var cleaned = rawCity
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "，,。！？!?·")))
        for suffix in ["的天气预报", "天气预报", "的气象", "的天气", "天气", "的气温", "气温"] where cleaned.count > suffix.count + 1 {
            if cleaned.hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        let country = rawCountry?.uppercased()
        if let tokyo = tokyoQuery(city: cleaned, region: rawRegion, country: country) { return tokyo }

        if let alias = spokenCityAliases[cleaned] {
            cleaned = alias
        }

        var extractedRegions: [String] = []
        if let rawRegion = rawRegion?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRegion.isEmpty {
            extractedRegions.append(rawRegion)
        }

        // Split explicit delimiters like "浙江 义乌", "浙江省, 义乌市", "浙江·义乌"
        if cleaned.unicodeScalars.contains(where: \.properties.isIdeographic) {
            let parts = cleaned
                .components(separatedBy: CharacterSet(charactersIn: " ,，·/-"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count >= 2, let last = parts.last, last.count >= 2 {
                extractedRegions.append(contentsOf: parts.dropLast())
                cleaned = last
            }
        }

        // Peel compound Chinese prefixes such as "浙江省金华市义乌市", "浙江义乌", "杭州市西湖区"
        if cleaned.unicodeScalars.allSatisfy(\.properties.isIdeographic), cleaned.count >= 4 {
            for entry in chineseProvinces.sorted(by: { $0.hanzi.count > $1.hanzi.count }) {
                for prefix in [entry.hanzi + "省", entry.hanzi + "市", entry.hanzi + "自治区",
                               entry.hanzi + "壮族自治区", entry.hanzi + "回族自治区",
                               entry.hanzi + "维吾尔自治区", entry.hanzi + "特别行政区", entry.hanzi] {
                    if cleaned.hasPrefix(prefix) {
                        let remainder = String(cleaned.dropFirst(prefix.count))
                        if remainder.count >= 2,
                           let firstChar = remainder.first, !"路街巷道号镇乡湾岛山湖江河海港站桥".contains(firstChar) {
                            extractedRegions.append(entry.hanzi)
                            cleaned = remainder
                            break
                        }
                    }
                }
            }
            // Peel prefecture prefix when formatted as "金华市义乌市" or "杭州市西湖区"
            if let shiIdx = cleaned.firstIndex(of: "市") {
                let after = cleaned[cleaned.index(after: shiIdx)...]
                if after.count >= 2 {
                    let prefecture = String(cleaned[..<shiIdx])
                    if prefecture.count >= 2 {
                        extractedRegions.append(prefecture)
                        cleaned = String(after)
                    }
                }
            }
        }

        if let alias = spokenCityAliases[cleaned] {
            cleaned = alias
        }
        let stripped = stripCitySuffix(cleaned)
        if let alias = spokenCityAliases[stripped] {
            cleaned = alias
        }

        var variants: [String] = [cleaned]
        let strippedAfterAlias = stripCitySuffix(cleaned)
        if strippedAfterAlias != cleaned, strippedAfterAlias.count >= 2 {
            // Open-Meteo stores county-level cities & districts without trailing 市/区/县 (e.g. "义乌", "昆山", "顺德").
            variants.append(strippedAfterAlias)
        }
        if cleaned.hasSuffix("新区"), cleaned.count >= 4 {
            variants.append(String(cleaned.dropLast(2)))
        }

        let mergedRegion = uniqueNonEmpty(extractedRegions).first
        return NormalizedPlaceQuery(
            coreCity: cleaned,
            region: mergedRegion,
            searchVariants: uniqueNonEmpty(variants),
            country: country
        )
    }

    nonisolated private static func tokyoQuery(city: String, region: String?, country: String?) -> NormalizedPlaceQuery? {
        guard country == nil || country == "JP" else { return nil }
        if let region, !region.isEmpty, !japanNames.contains(fold(region)), !tokyoNames.contains(fold(region)) {
            return nil
        }
        // The provider does not index the simplified spelling for Japan. Keep
        // the alias exact and country-qualified so the Chinese namesakes stay searchable.
        let name = fold(city).replacingOccurrences(
            of: #"^(?:日本国?|japan|jpn|jp)[\s,，·]*|[\s,，·]*(?:日本国?|japan|jpn|jp)$"#,
            with: "", options: .regularExpression
        )
        guard tokyoNames.contains(name) else { return nil }
        let ideographic = name.unicodeScalars.contains(where: \.properties.isIdeographic)
        return NormalizedPlaceQuery(
            coreCity: ideographic ? "東京" : "Tokyo", region: nil,
            searchVariants: ideographic ? ["東京", "Tokyo"] : ["Tokyo", "東京"], country: "JP"
        )
    }

    nonisolated static func regionMatches(_ region: String, admin1: String?, admin2: String?, country: String?) -> Bool {
        let regionTokens = regionComparisonTokens(region)
        guard !regionTokens.isEmpty else { return true }
        let placeFields = [admin1, admin2, country].compactMap { $0 }
        let placeTokens = Set(placeFields.flatMap(regionComparisonTokens))
        for rToken in regionTokens {
            for pToken in placeTokens {
                if rToken == pToken || (min(rToken.count, pToken.count) >= 2 && (rToken.contains(pToken) || pToken.contains(rToken))) {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private static func regionMatches(_ region: String, place: Place) -> Bool {
        regionMatches(region, admin1: place.admin1, admin2: place.admin2, country: place.country)
    }

    nonisolated private static func regionComparisonTokens(_ raw: String) -> [String] {
        let segments = raw
            .components(separatedBy: CharacterSet(charactersIn: " ,，·/-"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var tokens: [String] = []
        let inputs = segments.isEmpty ? [raw] : segments + [raw]
        for item in inputs {
            let stripped = stripRegionSuffix(item)
            let folded = fold(stripped)
            if !folded.isEmpty { tokens.append(folded) }
            let compact = folded.replacingOccurrences(of: " ", with: "")
            if !compact.isEmpty { tokens.append(compact) }

            for province in chineseProvinces {
                if stripped == province.hanzi || province.latin.contains(compact) {
                    tokens.append(fold(province.hanzi))
                    tokens.append(contentsOf: province.latin)
                }
            }

            if stripped.unicodeScalars.contains(where: \.properties.isIdeographic),
               let latin = stripped.applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripCombiningMarks, reverse: false) {
                let pinyin = fold(latin).replacingOccurrences(of: " ", with: "")
                if pinyin.count >= 3 { tokens.append(pinyin) }
            }
        }
        return uniqueNonEmpty(tokens)
    }

    nonisolated private static func stripCitySuffix(_ city: String) -> String {
        guard city.count > 2, let suffix = city.last, "市县縣区區州旗盟".contains(suffix) else { return city }
        return String(city.dropLast())
    }

    nonisolated private static func stripRegionSuffix(_ region: String) -> String {
        var value = region.trimmingCharacters(in: .whitespacesAndNewlines)
        let chineseSuffixes = [
            "维吾尔自治区", "壮族自治区", "回族自治区", "特别行政区", "特別行政區",
            "自治区", "自治區", "自治州", "地区", "地區", "省", "市", "县", "縣", "区", "區", "州", "盟", "都", "道", "府"
        ]
        for suffix in chineseSuffixes where value.count > suffix.count + 1 && value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
            break
        }
        let englishSuffixes = [" province", " prefecture", " state", " region", " county", " city", " shi", " sheng"]
        let lower = value.lowercased()
        for suffix in englishSuffixes where lower.count > suffix.count + 2 && lower.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return value
    }

    private static func isCity(_ place: Place) -> Bool {
        place.featureCode?.hasPrefix("PPL") == true || place.featureCode?.hasPrefix("ADM") == true
    }

    private static func adminImportance(_ featureCode: String?) -> Int {
        switch featureCode {
        case "PPLC": 6
        case "PPLA": 5
        case "PPLA2", "ADM2": 4
        case "PPLA3", "ADM3": 3
        case "PPLA4", "ADM4", "ADM1": 2
        default: 1
        }
    }

    private static func select(from candidates: [Place], named city: String) throws -> Place {
        let target = canonical(city)
        let exact = candidates.filter { canonical($0.name) == target }
        let ranked = (exact.isEmpty ? candidates : exact).sorted { lhs, rhs in
            let lPop = lhs.population ?? 0
            let rPop = rhs.population ?? 0
            if lPop != rPop { return lPop > rPop }
            return adminImportance(lhs.featureCode) > adminImportance(rhs.featureCode)
        }
        guard let first = ranked.first else { throw Issue("找不到「\(city)」，请补充省州或国家。") }
        let alternatives = ranked.dropFirst().filter { $0.label != first.label }
        if let second = alternatives.first {
            let firstPop = first.population ?? 0
            let secondPop = second.population ?? 0
            let firstRank = adminImportance(first.featureCode)
            let secondRank = adminImportance(second.featureCode)
            let majorBeatsMinor = firstRank >= 3 && secondRank <= 1 && secondPop < 50_000
            if !majorBeatsMinor {
                let bothUnpopulatedComparable = firstPop == 0 && secondPop == 0 && secondRank >= firstRank
                let populationClose = (firstPop > 0 || secondPop > 0)
                    && firstPop < max(50_000, secondPop * 10)
                    && (secondPop >= 15_000 || secondRank >= firstRank)
                if bothUnpopulatedComparable || populationClose {
                    throw ambiguous(first, second)
                }
            }
        }
        return first
    }

    private static func ambiguous(_ first: Place, _ second: Place) -> Issue {
        Issue("找到多个同名地点，例如 \(first.label) 和 \(second.label)。请确认省州或国家。", isAmbiguous: true)
    }

    private static func queryLanguage(city: String, region: String?) -> String {
        let query = city + (region ?? "")
        if query.unicodeScalars.contains(where: { (0x3040...0x30ff).contains($0.value) }) { return "ja" }
        if query.unicodeScalars.contains(where: \.properties.isIdeographic) {
            return Locale.current.language.languageCode?.identifier == "ja" ? "ja" : "zh"
        }
        return query.unicodeScalars.allSatisfy(\.isASCII) ? "en" : Locale.current.language.languageCode?.identifier ?? "en"
    }

    private static func text(_ key: String, _ args: [String: Any]) -> String? {
        guard let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
        else { return nil }
        return value
    }

    nonisolated private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func canonical(_ city: String) -> String {
        let name = fold(city)
        guard name.count > 1, let last = name.last, "市县縣区區".contains(last) else { return name }
        return String(name.dropLast())
    }

    nonisolated private static func uniqueNonEmpty(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }

    private static func integer(_ key: String, in args: [String: Any], range: ClosedRange<Int>) throws -> Int? {
        guard let value = args[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let int = Int(exactly: number.doubleValue), range.contains(int) else {
            throw Issue("天气参数 \(key) 必须是 \(range.lowerBound) 至 \(range.upperBound) 的整数。")
        }
        return int
    }

    nonisolated private static func rounded(_ coordinate: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), coordinate)
    }

    private static func loadWithRetry<T: Decodable>(_ host: String, _ path: String, _ query: [URLQueryItem],
                                                    valid: () -> Bool) async throws -> T {
        do {
            return try await load(host, path, query)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(220))
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            return try await load(host, path, query)
        }
    }

    private static func load<T: Decodable>(_ host: String, _ path: String, _ query: [URLQueryItem]) async throws -> T {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = path
        url.queryItems = query
        guard let endpoint = url.url else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: endpoint)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func value(_ value: Double?, _ unit: String) -> String {
        guard let value else { return "无数据" }
        return value.formatted(.number.precision(.fractionLength(0...1))) + unit
    }

    private static func symbol(_ code: Int?) -> String {
        guard let code else { return "cloud" }
        return switch code {
        case 0: "sun.max"
        case 1, 2: "cloud.sun"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51...57: "cloud.drizzle"
        case 61...67, 80...82: "cloud.rain"
        case 71...77, 85, 86: "cloud.snow"
        case 95, 96, 99: "cloud.bolt.rain"
        default: "cloud"
        }
    }

    private static func condition(_ code: Int?) -> String {
        switch code {
        case 0: "晴"
        case 1: "大致晴朗"
        case 2: "局部多云"
        case 3: "阴"
        case 45, 48: "有雾"
        case 51, 53, 55: "毛毛雨"
        case 56, 57, 66, 67: "冻雨"
        case 61, 63, 65: "降雨"
        case 71, 73, 75, 77, 85, 86: "降雪"
        case 80, 81, 82: "阵雨"
        case 95, 96, 99: "雷暴"
        default: PiriReplyCard.Weather.unavailableCondition
        }
    }

    private static func metCondition(_ symbolCode: String?) -> (title: String, symbol: String) {
        let base = (symbolCode ?? "").lowercased()
        if base.contains("thunder") { return ("雷阵雨", "cloud.bolt.rain") }
        if base.contains("snow") || base.contains("sleet") { return ("降雪", "cloud.snow") }
        if base.contains("rainshowers") { return ("阵雨", "cloud.rain") }
        if base.contains("lightrain") || base.contains("drizzle") { return ("小雨", "cloud.drizzle") }
        if base.contains("rain") { return ("降雨", "cloud.rain") }
        if base.contains("fog") { return ("有雾", "cloud.fog") }
        if base.contains("clearsky") { return ("晴", "sun.max") }
        if base.contains("fair") { return ("大致晴朗", "cloud.sun") }
        if base.contains("partlycloudy") { return ("多云", "cloud.sun") }
        if base.contains("cloudy") { return ("阴", "cloud") }
        return ("多云", "cloud")
    }

    private struct Geocoding: Decodable { let results: [Place]? }

    private struct Place: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
        var admin1: String?
        var admin2: String?
        var country: String?
        var population: Int?
        var featureCode: String?
        var timezone: String?
        var countryCode: String? = nil
        var label: String {
            var seen = Set<String>()
            return [name, admin1, country].compactMap { $0 }.filter { seen.insert(canonical($0)).inserted }
                .joined(separator: "，")
        }
        var receiptKey: String {
            if name == "当前位置" { return "device-location" }
            // Named forecasts are keyed to the same public city coordinates
            // sent to the provider. A device position uses only the token.
            return "city:\(rounded(latitude)),\(rounded(longitude))"
        }
        enum CodingKeys: String, CodingKey {
            case name, latitude, longitude, admin1, admin2, country, population, timezone
            case featureCode = "feature_code"
            case countryCode = "country_code"
        }
    }

    private struct Forecast: Decodable {
        let timezone: String
        let current: Current?
        let daily: Daily
        let hourly: Hourly?
        struct Current: Decodable {
            let time: String
            let temperature2m, apparentTemperature, relativeHumidity2m, windSpeed10m: Double?
            let weatherCode: Int?
            enum CodingKeys: String, CodingKey {
                case time, temperature2m = "temperature_2m", apparentTemperature = "apparent_temperature"
                case relativeHumidity2m = "relative_humidity_2m", windSpeed10m = "wind_speed_10m", weatherCode = "weather_code"
            }
        }
        struct Daily: Decodable {
            let time: [String]
            let temperature2mMax, temperature2mMin, precipitationProbabilityMax: [Double?]
            let weatherCode: [Int?]
            enum CodingKeys: String, CodingKey {
                case time, temperature2mMax = "temperature_2m_max", temperature2mMin = "temperature_2m_min"
                case precipitationProbabilityMax = "precipitation_probability_max", weatherCode = "weather_code"
            }
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature2m, precipitationProbability: [Double?]
            let weatherCode: [Int?]
            enum CodingKeys: String, CodingKey {
                case time, temperature2m = "temperature_2m", precipitationProbability = "precipitation_probability"
                case weatherCode = "weather_code"
            }
        }
    }

    private struct MetNorwayForecast: Decodable {
        let properties: Properties
        struct Properties: Decodable {
            let timeseries: [Entry]
        }
        struct Entry: Decodable {
            let time: String
            let data: EntryData
        }
        struct EntryData: Decodable {
            let instant: Instant
            let next1Hours: Period?
            let next6Hours: Period?
            let next12Hours: Period?
            enum CodingKeys: String, CodingKey {
                case instant
                case next1Hours = "next_1_hours"
                case next6Hours = "next_6_hours"
                case next12Hours = "next_12_hours"
            }
        }
        struct Instant: Decodable {
            let details: InstantDetails
        }
        struct InstantDetails: Decodable {
            let airTemperature: Double?
            let relativeHumidity: Double?
            let windSpeed: Double?
            enum CodingKeys: String, CodingKey {
                case airTemperature = "air_temperature"
                case relativeHumidity = "relative_humidity"
                case windSpeed = "wind_speed"
            }
        }
        struct Period: Decodable {
            let summary: Summary
            let details: PeriodDetails?
        }
        struct Summary: Decodable {
            let symbolCode: String?
            enum CodingKeys: String, CodingKey {
                case symbolCode = "symbol_code"
            }
        }
        struct PeriodDetails: Decodable {
            let precipitationAmount: Double?
            enum CodingKeys: String, CodingKey {
                case precipitationAmount = "precipitation_amount"
            }
        }
    }

    fileprivate struct Issue: Error {
        let message: String
        let isAmbiguous: Bool
        init(_ message: String, isAmbiguous: Bool = false) {
            self.message = message
            self.isAmbiguous = isAmbiguous
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

@MainActor
private final class PiriWeatherLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var result: CheckedContinuation<CLLocationCoordinate2D, Error>?
    private var timeout: Task<Void, Never>?
    private var requested = false

    func locate() async throws -> CLLocationCoordinate2D {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                result = continuation
                manager.delegate = self
                manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
                if manager.authorizationStatus == .notDetermined {
                    armTimeout(.seconds(35))
                    manager.requestWhenInUseAuthorization()
                }
                checkAuthorization()
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { checkAuthorization() }

    private func checkAuthorization() {
        guard result != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requested else { return }
            requested = true
            manager.requestLocation()
            armTimeout(.seconds(8))
        case .denied, .restricted:
            finish(.failure(PiriWeather.Issue("无法使用当前位置，请说出城市，或在系统设置中允许 Plaude 使用定位服务。")))
        case .notDetermined:
            break
        @unknown default:
            unavailable()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate) else { unavailable(); return }
        finish(.success(location.coordinate))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { unavailable() }

    private func armTimeout(_ duration: Duration) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.unavailable()
        }
    }

    private func unavailable() {
        finish(.failure(PiriWeather.Issue("暂时无法取得当前位置，请说出城市。")))
    }

    private func finish(_ value: Result<CLLocationCoordinate2D, Error>) {
        guard let continuation = result else { return }
        result = nil
        timeout?.cancel()
        manager.stopUpdatingLocation()
        manager.delegate = nil
        continuation.resume(with: value)
    }
}
