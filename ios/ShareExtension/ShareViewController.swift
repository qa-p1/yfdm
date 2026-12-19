import UIKit
import UniformTypeIdentifiers

/// "Share > yfdm": hands the shared link to the app and gets out of the way.
@objc(ShareViewController)
class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await forward() }
    }

    private func forward() async {
        var text: String?
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        outer: for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    text = url.absoluteString
                    break outer
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let s = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    text = s
                }
            }
            if text == nil { text = item.attributedContentText?.string }
            if text != nil { break }
        }
        if let text, var c = URLComponents(string: "yfdm://add") {
            c.queryItems = [URLQueryItem(name: "url", value: text)]
            if let url = c.url { await MainActor.run { openApp(url) } }
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    @MainActor private func openApp(_ url: URL) {
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = r.next
        }
    }
}
