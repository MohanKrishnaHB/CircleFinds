import UIKit

/// Self-contained replacement for receive_sharing_intent's RSIShareViewController.
///
/// That class lives in the same source file as the pod's Flutter plugin
/// registrant (SwiftReceiveSharingIntentPlugin.swift) — they share type/
/// constant definitions and can't be split — and that file both calls
/// addApplicationDelegate (disallowed in app-extension targets) and pulls in
/// an Objective-C header that hard-imports Flutter/Flutter.h, which this
/// extension has no access to (it doesn't run the Flutter engine at all;
/// only the main app does). See ios/Podfile for the full explanation.
///
/// This writes to the exact same App Group UserDefaults key and JSON shape
/// SwiftReceiveSharingIntentPlugin.handleUrl (running unmodified inside
/// Runner) already reads. Scope: text/link shares only, matching this
/// feature's deliberate v1 scope.
///
/// Deliberately does NOT attempt to redirect/launch the host app from here.
/// Apple's own extension-point documentation is explicit that only a Today
/// widget may call NSExtensionContext.open(_:completionHandler:) to open its
/// containing app — "no other app extension type" — and the classic
/// responder-chain-walking workaround other plugins use is undocumented and
/// has become unreliable on recent iOS versions (confirmed against this
/// device: neither approach actually opened the app). Instead, the shared
/// link is saved here, and lib/core/services/share_intent_service.dart
/// re-checks for a pending share every time the app resumes to the
/// foreground (not just on cold start) — so the flow is: share → extension
/// saves and closes → user switches to CircleFinds → app notices the
/// pending share on resume and opens the search.
class ShareViewController: UIViewController {
    private let kUserDefaultsKey = "ShareKey"
    private let kAppGroupIdKey = "AppGroupId"

    private let urlTypeIdentifier = "public.url"
    private let textTypeIdentifier = "public.plain-text"

    override func viewDidLoad() {
        super.viewDidLoad()
        handleShare()
    }

    private func handleShare() {
        // Apps like Amazon/Flipkart hand the share sheet several attachments
        // per item (e.g. a thumbnail image alongside the product URL), in no
        // guaranteed order — inspecting only the first attachment picked the
        // image and fell straight to `complete()` with nothing saved, which
        // looked like the popup opening and closing with no effect. Scan
        // every attachment on every input item instead, preferring a URL.
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let attachments = items.flatMap { $0.attachments ?? [] }

        if let urlAttachment = attachments.first(where: { $0.hasItemConformingToTypeIdentifier(urlTypeIdentifier) }) {
            urlAttachment.loadItem(forTypeIdentifier: urlTypeIdentifier) { [weak self] data, _ in
                self?.save(path: (data as? URL)?.absoluteString, type: "url")
            }
        } else if let textAttachment = attachments.first(where: { $0.hasItemConformingToTypeIdentifier(textTypeIdentifier) }) {
            textAttachment.loadItem(forTypeIdentifier: textTypeIdentifier) { [weak self] data, _ in
                self?.save(path: data as? String, type: "text")
            }
        } else {
            // Image/video/file share — out of scope for this pass, nothing to route.
            complete()
        }
    }

    private func save(path: String?, type: String) {
        guard let path, !path.isEmpty else {
            complete()
            return
        }

        let appGroupId = Bundle.main.object(forInfoDictionaryKey: kAppGroupIdKey) as? String
            ?? "group.\(hostAppBundleIdentifier())"
        let userDefaults = UserDefaults(suiteName: appGroupId)

        // Field names match SharedMediaFile's Codable shape exactly (the
        // struct receive_sharing_intent's Dart-facing code, running inside
        // Runner, decodes this JSON into).
        let payload: [[String: Any]] = [["path": path, "type": type]]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            userDefaults?.set(data, forKey: kUserDefaultsKey)
            userDefaults?.synchronize()
        }
        showSavedConfirmation()
    }

    private func hostAppBundleIdentifier() -> String {
        let ownId = Bundle.main.bundleIdentifier ?? ""
        guard let lastDot = ownId.lastIndex(of: ".") else { return ownId }
        return String(ownId[..<lastDot])
    }

    /// A successful save used to call `complete()` immediately, which closed
    /// the share sheet with no visible feedback at all — indistinguishable
    /// from the crash this replaced. iOS won't let this extension open the
    /// host app (see the class doc above), so a brief on-screen confirmation
    /// is the only way to show the share actually worked before handing
    /// control back to Amazon/Flipkart.
    private func showSavedConfirmation() {
        DispatchQueue.main.async { [weak self] in
            self?.presentConfirmation()
        }
    }

    private func presentConfirmation() {
        view.backgroundColor = .systemBackground

        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.tintColor = .systemGreen
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = "Saved — open CircleFinds to continue"
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 44),
            icon.heightAnchor.constraint(equalToConstant: 44),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.complete()
        }
    }

    private func complete() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
