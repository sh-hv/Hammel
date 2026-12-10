import UIKit

/// "Share > Hammel" from Pinterest (or any app that shares a link).
/// It copies the link to the clipboard and tries to open the app with hammel://open?u=<link>.
/// If iOS does not let the extension open the app, the link is still on the clipboard and the app picks it up when opened.
final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)

        let card = UIView()
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "..."
        card.addSubview(label)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 280),
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])

        loadText { [weak self] raw in
            DispatchQueue.main.async { self?.finish(raw) }
        }
    }

    // MARK: Reading the shared item

    private func loadText(_ done: @escaping (String?) -> Void) {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        let fallback = items.compactMap { $0.attributedContentText?.string }.first

        func fromText() {
            if let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.plain-text") }) {
                p.loadItem(forTypeIdentifier: "public.plain-text", options: nil) { item, _ in
                    done((item as? String) ?? fallback)
                }
            } else {
                done(fallback)
            }
        }

        if let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.url") }) {
            p.loadItem(forTypeIdentifier: "public.url", options: nil) { item, _ in
                if let u = item as? URL { done(u.absoluteString) }
                else if let s = item as? String { done(s) }
                else { fromText() }
            }
        } else {
            fromText()
        }
    }

    private static func firstURL(in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "https?://[^\\s<>\"']+", options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var u = ns.substring(with: m.range)
        let trailing = CharacterSet(charactersIn: ")]}.,;:!?\u{060C}\u{061B}")
        while let last = u.unicodeScalars.last, trailing.contains(last) { u.unicodeScalars.removeLast() }
        return u.isEmpty ? nil : u
    }

    // MARK: Hand over to the app

    private var arabic: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") }

    private func finish(_ raw: String?) {
        guard let raw = raw, let link = ShareViewController.firstURL(in: raw) else {
            label.text = arabic ? "ما لقيت رابط بالمشاركة" : "No link found in this share"
            close(after: 1.4)
            return
        }
        UIPasteboard.general.string = link
        label.text = arabic ? "تم نسخ الرابط. افتح Hammel" : "Link copied. Open Hammel"

        let enc = link.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? link
        if let url = URL(string: "hammel://open?u=" + enc) { openHostApp(url) }
        close(after: 1.4)
    }

    /// Extensions cannot call UIApplication.shared. This walks the responder chain to the app object and asks it to open the link.
    /// It works on many iOS versions but not all, which is why the link is also copied to the clipboard.
    private func openHostApp(_ url: URL) {
        let sel = NSSelectorFromString("openURL:")
        var r: UIResponder? = self
        while let cur = r {
            if cur.responds(to: sel) { _ = cur.perform(sel, with: url); return }
            r = cur.next
        }
    }

    private func close(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}
