import UIKit
import UniformTypeIdentifiers

/// Receives a link from the Share sheet and hands it to the main app.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        Task { await handOff() }
    }

    private func handOff() async {
        guard let link = await sharedLink() else {
            return finish(message: "No link found in what you shared.")
        }
        var components = URLComponents()
        components.scheme = "reelrecipe"
        components.host = "import"
        components.queryItems = [URLQueryItem(name: "url", value: link)]
        if let target = components.url, openMainApp(target) {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            // Backup route: the app has a Paste button on its import screen.
            UIPasteboard.general.string = link
            finish(message: "Link copied. Open ReelRecipe and tap Paste.")
        }
    }

    private func sharedLink() async -> String? {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier),
               let url = item as? URL {
                return url.absoluteString
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier),
               let text = item as? String, let url = firstLink(in: text) {
                return url
            }
        }
        for item in items {
            if let text = item.attributedContentText?.string, let url = firstLink(in: text) { return url }
        }
        return nil
    }

    private func firstLink(in text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range).compactMap(\.url).first?.absoluteString
    }

    /// Extensions can't open the app directly. This finds the host app's UIApplication through the
    /// responder chain and calls its open method by name, which keeps the extension build valid.
    private func openMainApp(_ url: URL) -> Bool {
        typealias OpenFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                let function = unsafeBitCast(current.method(for: selector), to: OpenFunction.self)
                function(current, selector, url as NSURL, [:] as NSDictionary, nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func finish(message: String) {
        let alert = UIAlertController(title: "ReelRecipe", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }
}
