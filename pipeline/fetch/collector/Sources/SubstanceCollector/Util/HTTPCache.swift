import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Hashes URL+method+body to a deterministic cache key. We use a manually-
/// folded FNV-1a so cache files persist across process invocations —
/// Swift's `Hasher` is per-process-seeded and would generate fresh names
/// every run.
private func cacheKey(method: String, url: URL, body: Data?) -> String {
    var fnv: UInt64 = 0xCBF2_9CE4_8422_2325
    func absorb(_ bytes: some Sequence<UInt8>) {
        for byte in bytes {
            fnv ^= UInt64(byte)
            fnv &*= 0x100_0000_01B3
        }
    }
    absorb(method.utf8)
    absorb([0x1F] as [UInt8])
    absorb(url.absoluteString.utf8)
    if let body {
        absorb([0x1F] as [UInt8])
        absorb(body)
    }
    return String(fnv, radix: 16)
}

/// Token-bucket rate limiter compatible with structured concurrency.
actor RateLimiter {
    private let interval: Duration
    private var nextAllowed: ContinuousClock.Instant = .now

    init(interval: Duration) {
        self.interval = interval
    }

    func wait() async {
        let now = ContinuousClock.now
        let scheduled = max(now, nextAllowed)
        nextAllowed = scheduled + interval
        if scheduled > now {
            try? await Task.sleep(for: scheduled - now)
        }
    }
}

/// HTTP client with disk caching and per-host rate limiting.
///
/// Cached entries live under `cacheDir/<scope>/<hex>.bin` and have no TTL —
/// the dataset is meant to be reproducible. Delete the cache directory to
/// force a refresh.
actor HTTPCache {
    private let cacheDir: URL
    private let session: URLSession
    private var limiters: [String: RateLimiter] = [:]
    private let defaultLimiter: RateLimiter
    private let offline: Bool
    private(set) var hits = 0
    private(set) var misses = 0

    init(cacheDir: URL, offline: Bool) {
        self.cacheDir = cacheDir
        self.offline = offline
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 180
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = [
            // Many hosts (Wikidata, Erowid) require a real UA.
            "User-Agent": "SubstanceCollector/1.0 (https://github.com/kageroumado/piru; piru-substance-collector)",
            "Accept-Encoding": "gzip, deflate",
        ]
        self.session = URLSession(configuration: cfg)
        self.defaultLimiter = RateLimiter(interval: .milliseconds(250))
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    /// Configure a per-host rate limit (e.g. PubChem requires ≤5 req/sec).
    func configureLimiter(host: String, interval: Duration) {
        limiters[host] = RateLimiter(interval: interval)
    }

    /// GET or POST that returns the response body. Always cached on success.
    func fetch(
        url: URL,
        method: String = "GET",
        body: Data? = nil,
        headers: [String: String] = [:],
        scope: String,
    ) async throws -> Data {
        let scopeDir = cacheDir.appendingPathComponent(scope, isDirectory: true)
        try? FileManager.default.createDirectory(at: scopeDir, withIntermediateDirectories: true)
        let key = cacheKey(method: method, url: url, body: body)
        let cacheFile = scopeDir.appendingPathComponent("\(key).bin")

        if FileManager.default.fileExists(atPath: cacheFile.path) {
            hits += 1
            return try Data(contentsOf: cacheFile)
        }

        if offline {
            throw HTTPError.offlineMiss(url: url)
        }

        misses += 1
        let host = url.host ?? "default"
        let limiter = limiters[host] ?? defaultLimiter

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let maxRetries = 4
        var lastStatus = -1
        for attempt in 0 ... maxRetries {
            await limiter.wait()
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: req)
            } catch {
                if attempt < maxRetries {
                    let backoff = min(60.0, pow(2.0, Double(attempt))) + Double.random(in: 0.0 ... 0.5)
                    try? await Task.sleep(for: .seconds(backoff))
                    continue
                }
                throw error
            }
            guard let http = response as? HTTPURLResponse else {
                throw HTTPError.badResponse(url: url)
            }
            lastStatus = http.statusCode
            if (200 ..< 300).contains(http.statusCode) {
                try data.write(to: cacheFile)
                return data
            }
            let retryable = http.statusCode == 408 || http.statusCode == 429 || (500 ..< 600).contains(http.statusCode)
            if retryable, attempt < maxRetries {
                let retryAfter = Self.retryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After"))
                let delay = retryAfter ?? (min(60.0, pow(2.0, Double(attempt))) + Double.random(in: 0.0 ... 0.5))
                try? await Task.sleep(for: .seconds(min(60.0, max(0.0, delay))))
                continue
            }
            throw HTTPError.httpStatus(url: url, status: http.statusCode)
        }
        throw HTTPError.httpStatus(url: url, status: lastStatus)
    }

    private static func retryAfterSeconds(_ header: String?) -> Double? {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let seconds = Double(raw) {
            return max(0.0, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return max(0.0, date.timeIntervalSinceNow)
            }
        }
        return nil
    }

    /// Same as `fetch` but tolerates 404 by returning nil and recording an
    /// empty cache entry so we don't re-request known-missing pages.
    func fetchOptional(
        url: URL,
        scope: String,
        headers: [String: String] = [:],
    ) async throws -> Data? {
        let scopeDir = cacheDir.appendingPathComponent(scope, isDirectory: true)
        try? FileManager.default.createDirectory(at: scopeDir, withIntermediateDirectories: true)
        let key = cacheKey(method: "GET", url: url, body: nil)
        let cacheFile = scopeDir.appendingPathComponent("\(key).bin")
        let missMarker = scopeDir.appendingPathComponent("\(key).miss")

        if FileManager.default.fileExists(atPath: missMarker.path) {
            hits += 1
            return nil
        }
        if FileManager.default.fileExists(atPath: cacheFile.path) {
            hits += 1
            return try Data(contentsOf: cacheFile)
        }
        if offline { return nil }

        do {
            return try await fetch(url: url, headers: headers, scope: scope)
        } catch let HTTPError.httpStatus(_, status) where status == 404 {
            // Record miss.
            try? Data().write(to: missMarker)
            return nil
        }
    }

    enum HTTPError: Error, LocalizedError {
        case badResponse(url: URL)
        case httpStatus(url: URL, status: Int)
        case offlineMiss(url: URL)

        var errorDescription: String? {
            switch self {
            case let .badResponse(u): "Bad response from \(u)"
            case let .httpStatus(u, s): "HTTP \(s) from \(u)"
            case let .offlineMiss(u): "Offline mode and cache miss for \(u)"
            }
        }
    }
}
