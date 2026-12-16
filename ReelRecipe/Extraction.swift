import Foundation
import AVFoundation
import Speech
import Vision
import FoundationModels
import CoreTransferable
import UniformTypeIdentifiers

struct ImportError: LocalizedError {
    let errorDescription: String?
    /// True when the recipe may be spoken in the video, so the app offers the video picker.
    let suggestsVideo: Bool
    init(_ message: String, suggestsVideo: Bool = false) {
        errorDescription = message
        self.suggestsVideo = suggestsVideo
    }
}

struct PickedVideo: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let copy = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

enum Extractor {
    enum Platform { case tikTok, instagram, youTube }

    static let noTextMessage = "There's no written recipe in that post. If it's spoken or shown in the video, save the video to your phone and choose it below."

    /// Pulls the first web link out of shared text.
    static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range).compactMap(\.url).first
    }

    static func platform(of url: URL) -> Platform? {
        guard let host = url.host()?.lowercased() else { return nil }
        func isDomain(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if isDomain("tiktok.com") { return .tikTok }
        if isDomain("instagram.com") { return .instagram }
        if isDomain("youtube.com") || host == "youtu.be" { return .youTube }
        return nil
    }

    /// Gets the caption or description for a TikTok, Instagram Reel or YouTube Short link.
    static func caption(for input: String) async throws -> String {
        guard let url = firstLink(in: input), url.scheme == "https", let source = platform(of: url) else {
            throw ImportError("That doesn't look like a TikTok, Instagram or YouTube link.")
        }
        let text: String
        switch source {
        case .tikTok: text = try await tikTokCaption(url)
        case .instagram: text = try await instagramCaption(url)
        case .youTube: text = try await youTubeCaption(url)
        }
        guard text.count >= 30 else { throw ImportError(noTextMessage, suggestsVideo: true) }
        return text
    }

    /// TikTok's public oEmbed endpoint returns the caption in `title`.
    private static func tikTokCaption(_ url: URL) async throws -> String {
        // Follow short links (vm.tiktok.com) to the full video address.
        let (_, first) = try await URLSession.shared.data(from: url)
        var request = URLComponents(string: "https://www.tiktok.com/oembed")!
        request.queryItems = [URLQueryItem(name: "url", value: (first.url ?? url).absoluteString)]
        let (data, _) = try await URLSession.shared.data(from: request.url!)
        struct Response: Decodable { let title: String }
        guard let result = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ImportError(noTextMessage, suggestsVideo: true)
        }
        return result.title
    }

    /// Instagram has no open caption API. Reading the public page works for many public
    /// posts, but Instagram can change or block it at any time.
    private static func instagramCaption(_ url: URL) async throws -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.query = nil
        parts.fragment = nil
        let page = try await html(parts.url!, userAgent: "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)")
        guard var text = metaContent("og:description", in: page) else {
            throw ImportError("Instagram wouldn't show this post's caption. Paste the caption instead, or save the video and use Choose video.")
        }
        // Instagram wraps it like: 12 likes, 3 comments - name on May 1, 2026: "caption"
        if let start = text.range(of: ": \"") { text = String(text[start.upperBound...]) }
        if text.hasSuffix("\".") { text.removeLast(2) } else if text.hasSuffix("\"") { text.removeLast() }
        return text
    }

    private static func youTubeCaption(_ url: URL) async throws -> String {
        var target = url
        if url.host()?.lowercased() == "youtu.be", let short = URL(string: "https://www.youtube.com/watch?v=\(url.lastPathComponent)") {
            target = short
        }
        let page = try await html(target, userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15")
        let title = metaContent("og:title", in: page) ?? ""
        var description = ""
        if let raw = firstMatch(#""shortDescription":"((?:[^"\\]|\\.)*)""#, in: page),
           let decoded = try? JSONDecoder().decode(String.self, from: Data("\"\(raw)\"".utf8)) {
            description = decoded
        }
        if description.isEmpty { description = metaContent("og:description", in: page) ?? "" }
        // Most Shorts have auto-generated captions, which cover recipes that are only spoken.
        let spoken = (try? await youTubeTranscript(in: page)) ?? ""
        return [title, String(description.prefix(1500)), spoken].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Reads the video's caption track. This is an unofficial route that YouTube can change.
    private static func youTubeTranscript(in page: String) async throws -> String {
        guard let marker = page.range(of: "\"captionTracks\":"),
              let array = jsonArray(startingAt: marker.upperBound, in: page),
              let tracks = try? JSONSerialization.jsonObject(with: Data(array.utf8)) as? [[String: Any]],
              !tracks.isEmpty else { return "" }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let track = tracks.first { ($0["languageCode"] as? String)?.hasPrefix(language) == true } ?? tracks[0]
        guard let base = track["baseUrl"] as? String, var parts = URLComponents(string: base),
              parts.host?.hasSuffix("youtube.com") == true else { return "" }
        parts.scheme = "https"
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "fmt" } + [URLQueryItem(name: "fmt", value: "json3")]
        guard let url = parts.url else { return "" }
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return "" }
        var words: [String] = []
        for event in events {
            guard let segments = event["segs"] as? [[String: Any]] else { continue }
            var line = ""
            for segment in segments { line += segment["utf8"] as? String ?? "" }
            words.append(line)
        }
        return words.joined(separator: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns the JSON array that starts at `index`, matching brackets while skipping quoted text.
    private static func jsonArray(startingAt index: String.Index, in text: String) -> String? {
        guard text[index...].first == "[" else { return nil }
        var depth = 0, inString = false, escaped = false
        var cursor = index
        while cursor < text.endIndex {
            let c = text[cursor]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "[" {
                depth += 1
            } else if c == "]" {
                depth -= 1
                if depth == 0 { return String(text[index...cursor]) }
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private static func html(_ url: URL, userAgent: String) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, _) = try await URLSession.shared.data(for: request)
        return String(decoding: data, as: UTF8.self)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func metaContent(_ name: String, in page: String) -> String? {
        guard let tags = try? NSRegularExpression(pattern: #"<meta\s[^>]*>"#, options: .caseInsensitive) else { return nil }
        let ns = page as NSString
        for match in tags.matches(in: page, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            guard firstMatch(#"(?:property|name)\s*=\s*"([^"]+)""#, in: tag) == name,
                  let content = firstMatch(#"content\s*=\s*"([^"]*)""#, in: tag) else { continue }
            return decodeEntities(content)
        }
        return nil
    }

    private static func decodeEntities(_ text: String) -> String {
        var out = text
        for (entity, character) in ["&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            out = out.replacingOccurrences(of: entity, with: character)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = out as NSString
            // Work backwards so earlier positions stay valid as text is replaced.
            for match in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let radix = ns.substring(with: match.range(at: 1)) == "x" ? 16 : 10
                if let code = UInt32(ns.substring(with: match.range(at: 2)), radix: radix), let scalar = Unicode.Scalar(code) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: String(Character(scalar)))
                }
            }
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    static func text(fromVideo url: URL) async throws -> String {
        // A silent or music-only video can still have on-screen text.
        let spoken = (try? await transcript(of: url)) ?? ""
        let onScreen = try await screenText(of: url)
        if spoken.isEmpty && onScreen.isEmpty { throw ImportError("No speech or on-screen text found.") }
        return "SPOKEN:\n\(spoken)\n\nON SCREEN:\n\(onScreen)"
    }

    private static func transcript(of video: URL) async throws -> String {
        let audio = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: video),
                                                presetName: AVAssetExportPresetAppleM4A) else { return "" }
        try await export.export(to: audio, as: .m4a)

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return "" }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: audio)) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await text
    }

    private static func screenText(of video: URL) async throws -> String {
        let asset = AVURLAsset(url: video)
        let seconds = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        var lines: [String] = []
        var seen = Set<String>()
        // One frame every 2 seconds, up to 3 minutes.
        for t in stride(from: 0.5, to: min(seconds, 180), by: 2) {
            let frame = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            for observation in try await RecognizeTextRequest().perform(on: frame) {
                if let line = observation.topCandidates(1).first?.string,
                   seen.insert(line.lowercased()).inserted {
                    lines.append(line)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    static func recipe(from text: String) async throws -> ExtractedRecipe {
        guard case .available = SystemLanguageModel.default.availability else {
            throw ImportError("Apple Intelligence isn't available. Turn it on in Settings, or use a supported device.")
        }
        let session = LanguageModelSession(instructions: """
            Turn text from a cooking video into a recipe. Use only what the text says. \
            Never invent ingredients or amounts. Ignore hashtags and requests to follow or like.
            """)
        // The on-device model has a small context window, so long input is cut off.
        let recipe = try await session.respond(to: String(text.prefix(6000)), generating: ExtractedRecipe.self).content
        if recipe.ingredients.isEmpty { throw ImportError("No recipe found in the written text. If it's spoken or shown in the video, save the video to your phone and choose it below.", suggestsVideo: true) }
        return recipe
    }
}
