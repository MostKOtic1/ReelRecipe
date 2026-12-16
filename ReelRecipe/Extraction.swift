import Foundation
import AVFoundation
import Speech
import Vision
import FoundationModels
import CoreTransferable
import UniformTypeIdentifiers

struct ImportError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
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
    /// TikTok's public oEmbed endpoint returns the caption in `title`.
    static func tikTokCaption(for link: String) async throws -> String {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", let host = url.host(),
              host == "tiktok.com" || host.hasSuffix(".tiktok.com") else {
            throw ImportError("Only TikTok links can be read. For Instagram, paste the caption or pick a video.")
        }
        // Follow short links (vm.tiktok.com) to the full video address.
        let (_, first) = try await URLSession.shared.data(from: url)
        var request = URLComponents(string: "https://www.tiktok.com/oembed")!
        request.queryItems = [URLQueryItem(name: "url", value: (first.url ?? url).absoluteString)]
        let (data, _) = try await URLSession.shared.data(from: request.url!)
        struct Response: Decodable { let title: String }
        guard let result = try? JSONDecoder().decode(Response.self, from: data), !result.title.isEmpty else {
            throw ImportError("No caption found. Try picking a saved video instead.")
        }
        return result.title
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
        return try await session.respond(to: String(text.prefix(6000)), generating: ExtractedRecipe.self).content
    }
}
