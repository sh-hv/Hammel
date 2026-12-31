import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage("appTheme") private var theme = "system"
    @AppStorage("savePhotos") private var savePhotos = true
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer
    @ObservedObject private var engine = ExtractorEngine.shared
    @State private var importStatus = ""
    @State private var importOK = false
    @State private var showAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    private var engineSizeText: String { ByteCountFormatter.string(fromByteCount: engine.info.size, countStyle: .file) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 22) {
                    card("language_section") {
                        CapsulePicker(selection: $localizer.currentLanguage,
                                      options: [("ar", "arabic"), ("en", "english")])
                    }

                    card("theme_section") {
                        CapsulePicker(selection: $theme,
                                      options: [("light", "light_theme"), ("dark", "dark_theme"), ("system", "system_theme")])
                    }

                    card("downloads_section", footer: "files_hint") {
                        Toggle("save_photos_toggle".localized(), isOn: $savePhotos)
                            .toggleStyle(MonoToggleStyle())
                    }

                    card("youtube_engine_section", footer: "engine_hint") {
                        row("engine_source", (engine.info.imported ? "engine_imported" : "engine_builtin").localized())
                        Divider()
                        row("engine_file", engine.info.fileName)
                        Divider()
                        row("engine_version", "v\(engine.info.version) • \(engineSizeText)")
                        Button {
                            FilePicker.shared.present { url in
                                guard let url = url else { return }
                                handleImport(.success([url]))
                            }
                        } label: {
                            Text("engine_import".localized())
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(Color(.systemBackground))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Capsule().fill(Color.primary))
                        }
                        .buttonStyle(PlayerPressStyle())
                        if !importStatus.isEmpty {
                            Text(importStatus)
                                .font(.footnote)
                                .foregroundColor(importOK ? .green : .red)
                        }
                        if engine.info.imported {
                            Button {
                                engine.resetToBuiltIn()
                                show("alert_title", "engine_reset_done".localized())
                            } label: {
                                Text("engine_reset".localized())
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.red)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(Capsule().fill(Color.red.opacity(0.1)))
                            }
                            .buttonStyle(PlayerPressStyle())
                        }
                    }

                    card("about_section") {
                        linkRow("developer", "NEGAN", "https://t.me/v505k")
                        Divider()
                        linkRow("support", "X", "https://t.me/sh_hv")
                        Divider()
                        linkRow("channel", "ARAB IPA", "https://t.me/ipaarab")
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("warning_title".localized())
                                .font(.subheadline.bold())
                                .foregroundColor(.red)
                            Text("warning_message".localized())
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .dockSpace()
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("settings_tab".localized())
            .alert(isPresented: $showAlert) {
                Alert(title: Text(alertTitle.localized()), message: Text(alertMessage),
                      dismissButton: .default(Text("ok_button".localized())))
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func card<Content: View>(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.localized())
                .font(.subheadline)
                .foregroundColor(.secondary)
                .padding(.horizontal, 6)
            VStack(spacing: 14) { content() }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground)))
            if let footer = footer {
                Text(footer.localized())
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.localized())
            Spacer()
            Text(value).foregroundColor(.secondary).lineLimit(1)
        }
    }

    private func linkRow(_ title: String, _ name: String, _ url: String) -> some View {
        HStack {
            Text(title.localized())
            Spacer()
            Link(destination: URL(string: url)!) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
        }
    }

    private func show(_ titleKey: String, _ message: String) {
        alertTitle = titleKey
        alertMessage = message
        showAlert = true
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        func bad(_ detail: String) {
            importOK = false
            importStatus = "engine_import_bad".localized() + ": " + detail
            show("engine_import_bad", detail)
        }
        switch result {
        case .failure(let e):
            bad(e.localizedDescription)
        case .success(let urls):
            guard let u = urls.first else { return }
            engine.importFile(at: u) { r in
                switch r {
                case .success(let v):
                    importOK = true
                    importStatus = "engine_import_ok".localized() + " • \(u.lastPathComponent) • v\(v)"
                    show("alert_title", importStatus)
                case .failure(let e):
                    if case .message(let m) = e { bad(m) } else { bad("engine_failed".localized()) }
                }
            }
        }
    }
}


/// Segmented control in the style of the dock: the highlight slides between the options.
struct CapsulePicker: View {
    @Binding var selection: String
    let options: [(value: String, title: String)]
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = selection == option.value
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { selection = option.value }
                } label: {
                    Text(option.title.localized())
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(selected ? Color(.systemBackground) : .primary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            ZStack {
                                if selected {
                                    Capsule().fill(Color.primary)
                                        .matchedGeometryEffect(id: "choice", in: highlight)
                                }
                            }
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

/// Presents the system file picker straight from UIKit (more reliable than SwiftUI's fileImporter/sheet when the
/// screen also has alerts or sheets). Accepts ANY file and works on a copy inside the app.
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
    private var onPick: ((URL?) -> Void)?

    func present(onPick: @escaping (URL?) -> Void) {
        guard let top = FilePicker.topViewController() else { onPick(nil); return }
        self.onPick = onPick
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let cb = onPick
        onPick = nil
        cb?(urls.first)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onPick = nil }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
