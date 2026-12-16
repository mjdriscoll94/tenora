import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
final class SavedShareViewController: UIViewController {
    private var model: SavedShareModel?
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = SavedShareModel(context: extensionContext)
        self.model = model
        let host = UIHostingController(rootView: SavedShareExtensionView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@MainActor
private final class SavedShareModel: ObservableObject {
    @Published var text = ""
    @Published var media: [SavedIncomingMedia] = []
    @Published var loading = true
    @Published var saving = false
    @Published var message: String?
    private let context: NSExtensionContext?
    private let profile: String?

    init(context: NSExtensionContext?) {
        self.context = context
        profile = UserDefaults(suiteName: SavedPaths.group)?.string(forKey: SavedPaths.activeProfileKey)
    }

    var canSave: Bool { profile != nil && !loading && !saving && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty) }
    func cancel() { context?.completeRequest(returningItems: nil) }

    func load() async {
        defer { loading = false }
        guard profile != nil else { message = "Open Tenora once to prepare your private Saved collection, then share again."; return }
        do {
            var pieces: [String] = []
            for item in (context?.inputItems as? [NSExtensionItem]) ?? [] {
                if let content = item.attributedContentText?.string, !content.isEmpty { pieces.append(content) }
                for provider in item.attachments ?? [] {
                    if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                        guard media.count < 8 else { throw SavedError.tooLarge }
                        let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                                if let data { continuation.resume(returning: data) }
                                else { continuation.resume(throwing: error ?? SavedError.unsupportedMedia) }
                            }
                        }
                        guard data.count <= 25_000_000, media.reduce(0, { $0 + $1.data.count }) + data.count <= 30_000_000 else { throw SavedError.tooLarge }
                        let suffix = provider.registeredTypeIdentifiers.compactMap(UTType.init).first { $0.conforms(to: .image) }?.preferredFilenameExtension ?? "jpg"
                        media.append(SavedIncomingMedia(data: data, kind: .photo, fileExtension: suffix))
                    } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                        let item = try await loadItem(provider, type: UTType.url.identifier)
                        if let url = item as? URL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { pieces.append(url.absoluteString) }
                    } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                        let item = try await loadItem(provider, type: UTType.plainText.identifier)
                        if let string = item as? String { pieces.append(string) }
                    }
                }
            }
            text = pieces.reduce(into: [String]()) { result, value in if !result.contains(value) { result.append(value) } }.joined(separator: "\n\n")
            if text.isEmpty && media.isEmpty { message = "Share a thought, web link, or photo to save it in Tenora." }
        } catch {
            message = "Some content couldn't be loaded. Cancel and share a smaller selection so nothing is left out."
            text = ""; media = []
        }
    }

    private func loadItem(_ provider: NSItemProvider, type: String) async throws -> NSSecureCoding {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { value, error in
                if let value { continuation.resume(returning: value) }
                else { continuation.resume(throwing: error ?? SavedError.unsupportedMedia) }
            }
        }
    }

    func save() {
        guard canSave, let profile, let group = SavedPaths.groupURL() else { return }
        guard UserDefaults(suiteName: SavedPaths.group)?.string(forKey: SavedPaths.activeProfileKey) == profile else {
            message = "Your active Tenora profile changed. Open Tenora, then share again."
            return
        }
        saving = true
        do {
            try SavedIncomingPacket(profile: profile, text: text, media: media).enqueue(in: group)
            context?.completeRequest(returningItems: nil)
        } catch { message = "Tenora couldn't save this item. Your original is unchanged. Try again."; saving = false }
    }
}

private struct SavedShareExtensionView: View {
    @ObservedObject var model: SavedShareModel
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Private Saved", systemImage: "lock")
                    if model.loading { ProgressView("Preparing your capture…") }
                    else {
                        TextField("Add a thought…", text: $model.text, axis: .vertical).lineLimit(5...14)
                        if !model.media.isEmpty { Label("\(model.media.count) photo\(model.media.count == 1 ? "" : "s") included", systemImage: "photo") }
                    }
                } footer: { Text("Saved on this device. Nothing is shared with your household.") }
                if let message = model.message { Section { Text(message).foregroundStyle(Color.tenoraSecondaryText) } }
            }.scrollContentBackground(.hidden).background(TenoraScreenBackground()).tint(.tenoraForest).navigationTitle("Save to Tenora")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancel() }.disabled(model.saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { model.save() }.disabled(!model.canSave) }
            }
        }
    }
}
