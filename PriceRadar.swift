import Foundation

actor PriceRadar {
    static let shared = PriceRadar(preferences: .standard)
    static let index = URL(string: "https://data.priceai.cc/latest.json")!
    static let cacheKey = "priceRadarSnapshot.v2"
    private let preferences: UserDefaults?
    private let read: (URL) async throws -> Data
    private var cached: ChannelSnapshot?
    private var lastAttempt: Date?
    private var succeeded = false

    init(preferences: UserDefaults? = nil, read: @escaping (URL) async throws -> Data = PriceRadar.download) {
        self.preferences = preferences
        self.read = read
        cached = Self.restore(preferences)
        let attempt = preferences?.object(forKey: "radarLastAttempt") as? Date
        lastAttempt = attempt
        succeeded = cached != nil && preferences?.object(forKey: "radarLastSuccess") as? Date == attempt
    }

    static func restore(_ prefs: UserDefaults?) -> ChannelSnapshot? {
        guard let data = prefs?.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(ChannelSnapshot.self, from: data)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 18
        config.requestCachePolicy = .useProtocolCachePolicy
        config.httpAdditionalHeaders = ["User-Agent": "QuotaBar/PriceRadar", "Accept": "application/json"]
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              http.mimeType == "application/json", data.count <= (url == index ? 8192 : 3_000_000)
        else { throw URLError(.badServerResponse) }
        return data
    }

    private struct Feed: Decodable {
        let schema_version, snapshot_id: String
        let generated_at: Date
        let stale: Bool
        let snapshot_url: String?
        let products: [Product]?
    }
    private struct Product: Decodable {
        let id, slug, platform: String
        let in_stock_count: Int
        let lowest_price: Double?
        let lowest_offer: Offer?
        let snapshot_generated_at: Date
        let presets: [Preset]
    }
    private struct Preset: Decodable {
        let label: String
        let generated_at: Date
        let top_offers: [Offer]
    }
    private struct Offer: Decodable {
        let status, currency: String
        let price: Double
        let effective_status: String?
        var cny: Double? {
            guard status == "in_stock" || status == "low_stock", currency == "CNY", (effective_status ?? "available") == "available",
                  price >= 0.01, price <= 1_000_000 else { return nil }
            return price
        }
    }

    private static func decode(_ data: Data) throws -> Feed {
        let decoder = JSONDecoder()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let whole = Date.ISO8601FormatStyle()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? fractional.parse(value) { return date }
            return try whole.parse(value)
        }
        let feed = try decoder.decode(Feed.self, from: data)
        guard feed.schema_version == "price-radar.v1", feed.generated_at <= Date().addingTimeInterval(300) else {
            throw URLError(.badServerResponse)
        }
        return feed
    }

    func fetch(now: Date = Date()) async throws -> ChannelSnapshot {
        if let lastAttempt, (0..<60).contains(now.timeIntervalSince(lastAttempt)) {
            if let cached, succeeded { return cached }
            throw URLError(.resourceUnavailable)
        }
        lastAttempt = now
        succeeded = false
        preferences?.set(now, forKey: "radarLastAttempt")
        let index = try Self.decode(await read(Self.index))
        let id = index.snapshot_id
        guard id.range(of: #"^[A-Za-z0-9_-]{10,100}$"#, options: .regularExpression) != nil,
              let address = index.snapshot_url, address == "https://data.priceai.cc/v1/snapshots/\(id).json",
              let url = URL(string: address), index.generated_at.timeIntervalSince(cached?.generatedAt ?? .distantPast) >= -0.000001 else {
            throw URLError(.badServerResponse)
        }
        if var cached, cached.id == id {
            guard abs(cached.generatedAt.timeIntervalSince(index.generated_at)) < 0.000001 else {
                throw URLError(.badServerResponse)
            }
            if index.stale && !cached.stale {
                cached.stale = true
                preferences?.set(try JSONEncoder().encode(cached), forKey: Self.cacheKey)
                self.cached = cached
            }
            preferences?.set(now, forKey: "radarLastSuccess")
            succeeded = true
            return cached
        }
        let feed = try Self.decode(await read(url))
        guard feed.snapshot_id == id, feed.generated_at == index.generated_at, feed.stale == index.stale,
              let rows = feed.products else { throw URLError(.badServerResponse) }
        var quotes: [Subscription: ChannelQuote] = [:]
        for row in rows {
            guard let plan = Subscription(rawValue: row.id), row.slug == row.id, row.platform == "ChatGPT" else { continue }
            let time = row.snapshot_generated_at
            // 商品独立更新，可能比索引的生成时间晚；以本机时间排除未来值。
            guard quotes[plan] == nil, row.in_stock_count >= 0, time <= now.addingTimeInterval(300) else {
                throw URLError(.badServerResponse)
            }
            if let previous = cached?.quotes[plan], let stamp = previous.timestamp,
               time.timeIntervalSince(stamp) < -0.000001 {
                quotes[plan] = previous
                continue
            }
            let offer = row.lowest_offer?.cny
            let price = row.in_stock_count > 0 && offer == row.lowest_price ? offer : nil
            let warranty = row.presets.first { $0.label == "质保" && abs(time.timeIntervalSince($0.generated_at)) <= 7200 }?
                .top_offers.compactMap(\.cny).min()
            quotes[plan] = ChannelQuote(count: row.in_stock_count, price: price,
                                        warranty: price == nil ? nil : warranty, timestamp: time)
        }
        guard !quotes.isEmpty else { throw URLError(.cannotParseResponse) }
        let result = ChannelSnapshot(generatedAt: feed.generated_at, quotes: quotes, id: id, stale: feed.stale)
        cached = result
        succeeded = true
        preferences?.set(try JSONEncoder().encode(result), forKey: Self.cacheKey)
        preferences?.set(now, forKey: "radarLastSuccess")
        return result
    }
}
