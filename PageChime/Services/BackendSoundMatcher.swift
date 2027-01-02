import Foundation

/// Sends newly read text to the PageChime API, which asks the LLM for
/// one-shot sounds and the scene's ambience. The OpenAI key stays on the
/// server.
final class BackendSoundMatcher: SoundMatching, PageAnalyzing, ReadingTagging {
    private let backend: Backend?
    /// The reading in progress, sent with live analysis so the server can
    /// count free readings without a book.
    /// Set on the main thread, read by analysis tasks on others.
    private var reading: [String: String]? {
        get { readingLock.withLock { _reading } }
        set { readingLock.withLock { _reading = newValue } }
    }
    private var _reading: [String: String]?
    private let readingLock = NSLock()

    func tagReading(id: UUID, mode: ReadingMode) {
        reading = ["id": id.uuidString, "mode": mode.rawValue]
    }

    init(backend: Backend? = .shared) {
        self.backend = backend
    }

    func analyze(text: String, context: String) async throws -> SoundAnalysis {
        guard let backend else { throw BackendError.notConfigured }

        var body: [String: Any] = ["text": text, "context": context]
        if let reading { body["reading"] = reading }
        let (status, json) = try await backend.authorized { token in
            try await backend.api.post("/v1/analyze", body: body, bearer: token)
        }
        try Self.check(status, json)
        return try Self.parse(json)
    }

    func analyzePage(_ request: PageAnalysisRequest) async throws -> PageAnalysis {
        guard let backend else { throw BackendError.notConfigured }

        var body: [String: Any] = ["text": request.text, "context": request.context]
        if !request.next.isEmpty { body["next"] = request.next }
        if !request.overview.isEmpty { body["overview"] = request.overview }
        if let number = request.pageNumber { body["pageNumber"] = number }
        if let picture = request.picture { body["image"] = picture.base64EncodedString() }
        if let scanID = request.scanID, request.picture != nil { body["scan"] = scanID }
        // With an ISBN the page also goes into the book's shared plan.
        var path = "/v1/analyze-page"
        if let isbn = request.isbn, ISBN.isValid(isbn), request.pageNumber != nil {
            path = "/v1/books/\(isbn)/pages"
            body["language"] = request.language.rawValue
        }
        let (status, json) = try await backend.authorized { token in
            try await backend.pages.post(path, body: body, bearer: token)
        }
        try Self.check(status, json)
        let analysis = Self.parsePage(json)
        if analysis.pictureSkipped {
            await MainActor.run { NotificationCenter.default.post(name: .freeScansUsedUp, object: nil) }
        }
        return analysis
    }

    func overview(of pages: [String]) async throws -> BookOverview {
        try await overview(of: pages, isbn: nil, language: .english)
    }

    func overview(of pages: [String], isbn: String?, language: ReadingLanguage) async throws -> BookOverview {
        guard let backend else { throw BackendError.notConfigured }

        var body: [String: Any] = ["pages": pages]
        if let isbn {
            body["isbn"] = isbn
            body["language"] = language.rawValue
        }
        let (status, json) = try await backend.authorized { token in
            try await backend.pages.post("/v1/book/overview", body: body, bearer: token)
        }
        try Self.check(status, json)
        return BookOverview(brief: json["brief"] as? String ?? "", sounds: json["sounds"] as? [String] ?? [])
    }

    func sharedPlan(isbn: String, language: ReadingLanguage) async throws -> SharedBookPlan? {
        guard let backend else { throw BackendError.notConfigured }
        guard ISBN.isValid(isbn) else { return nil }
        let (status, result) = try await backend.authorized { token in
            try await backend.pages.get("/v1/books/\(isbn)?language=\(language.rawValue)", bearer: token)
        }
        if status == 404 { return nil }
        guard status == 200 else { throw BackendError.http(status) }
        return try JSONDecoder().decode(SharedBookPlan.self, from: result.data)
    }

    func predictFromCover(title: String, picture: Data?, language: ReadingLanguage) async throws -> CoverPrediction {
        guard let backend else { throw BackendError.notConfigured }
        var body: [String: Any] = ["title": title, "language": language.rawValue]
        if let picture { body["image"] = picture.base64EncodedString() }
        let (status, json) = try await backend.authorized { token in
            try await backend.pages.post("/v1/book/predict", body: body, bearer: token)
        }
        try Self.check(status, json)
        return CoverPrediction(sounds: json["sounds"] as? [String] ?? [], ambience: json["ambience"] as? [String] ?? [])
    }

    static func parsePage(_ json: [String: Any]) -> PageAnalysis {
        let cues = (json["cues"] as? [[String: Any]] ?? []).compactMap { item -> LLMSoundMatch? in
            guard let id = item["id"] as? String, let trigger = item["trigger"] as? String else { return nil }
            return LLMSoundMatch(id: id, trigger: trigger)
        }
        return PageAnalysis(
            cues: cues,
            ambience: json["ambience"] as? [String],
            ambienceSeconds: json["ambienceSeconds"] as? Int,
            upcoming: json["upcoming"] as? [String] ?? [],
            elements: json["elements"] as? [String] ?? [],
            arrival: json["arrival"] as? String,
            pictureSkipped: json["pictureSkipped"] as? Bool ?? false
        )
    }

    /// Unknown ids are passed through; the view model only plays sounds the
    /// app or its sound library knows.
    /// A non-200 answer as an error; the device's daily AI allowance used
    /// up is told apart from other refusals.
    static func check(_ status: Int, _ json: [String: Any]) throws {
        guard status != 200 else { return }
        if status == 429, json["code"] as? String == "daily_limit" { throw BackendError.dailyLimit }
        if status == 429, json["code"] as? String == "free_limit" { throw BackendError.freeLimit(perDay: json["perDay"] as? Int) }
        if status == 429, json["code"] as? String == "plan_limit" {
            throw BackendError.planLimit(until: (json["resetsAt"] as? String).flatMap(Self.parseDate))
        }
        throw BackendError.http(status)
    }

    /// The server's dates: ISO 8601, with or without milliseconds.
    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    static func parse(_ json: [String: Any]) throws -> SoundAnalysis {
        guard let sounds = json["sounds"] as? [[String: Any]] else { throw BackendError.invalidResponse }
        let matches = sounds.compactMap { item -> LLMSoundMatch? in
            guard let id = item["id"] as? String, let trigger = item["trigger"] as? String else { return nil }
            return LLMSoundMatch(id: id, trigger: trigger)
        }
        return SoundAnalysis(
            sounds: matches,
            ambience: json["ambience"] as? [String],
            upcoming: json["upcoming"] as? [String] ?? [],
            missing: (json["missing"] as? [[String: Any]] ?? []).map { $0["trigger"] as? String ?? "" }
        )
    }
}
