import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage("appTheme") private var theme = "system"
    @AppStorage("appColor") private var color = AppColor.original.rawValue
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
            List {
                Section(header: Text("language_section".localized())) {
                    Picker("", selection: $localizer.currentLanguage) {
                        Text("arabic".localized()).tag("ar")
                        Text("english".localized()).tag("en")
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }

                Section(header: Text("theme_section".localized())) {
                    Picker("", selection: $theme) {
                        Text("light_theme".localized()).tag("light")
                        Text("dark_theme".localized()).tag("dark")
                        Text("system_theme".localized()).tag("system")
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }

                Section(header: Text("color_section".localized())) {
                    Picker("", selection: $color) {
                        ForEach(AppColor.allCases, id: \.rawValue) { c in
                            HStack {
                                Circle().fill(c.color).frame(width: 20, height: 20)
                                Text(c.localizedName)
                            }
                            .tag(c.rawValue)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }

                Section(header: Text("downloads_section".localized()), footer: Text("files_hint".localized())) {
                    Toggle("save_photos_toggle".localized(), isOn: $savePhotos)
                        .toggleStyle(SwitchToggleStyle(tint: appColor))
                }

                Section(header: Text("youtube_engine_section".localized()), footer: Text("engine_hint".localized())) {
                    HStack {
                        Text("engine_source".localized())
                        Spacer()
                        Text((engine.info.imported ? "engine_imported" : "engine_builtin").localized()).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("engine_file".localized())
                        Spacer()
                        Text(engine.info.fileName).foregroundColor(.secondary).lineLimit(1)
                    }
                    HStack {
                        Text("engine_version".localized())
                        Spacer()
                        Text("v\(engine.info.version) • \(engineSizeText)").foregroundColor(.secondary)
                    }
                    Button("engine_import".localized()) {
                        FilePicker.shared.present { url in
                            guard let url = url else { return }
                            handleImport(.success([url]))
                        }
                    }
                    .foregroundColor(appColor)
                    if !importStatus.isEmpty {
                        Text(importStatus)
                            .font(.footnote)
                            .foregroundColor(importOK ? .green : .red)
                    }
                    if engine.info.imported {
                        Button("engine_reset".localized(), role: .destructive) {
                            engine.resetToBuiltIn()
                            show("alert_title", "engine_reset_done".localized())
                        }
                    }
                }

                Section(header: Text("about_section".localized())) {
                    HStack {
                        Text("developer".localized())
                        Spacer()
                        Link("NEGAN", destination: URL(string: "https://t.me/v505k")!)
                            .foregroundColor(appColor)
                    }
                    HStack {
                        Text("support".localized())
                        Spacer()
                        Link("X", destination: URL(string: "https://t.me/sh_hv")!)
                            .foregroundColor(appColor)
                    }
                    HStack {
                        Text("channel".localized())
                        Spacer()
                        Link("ARAB IPA", destination: URL(string: "https://t.me/ipaarab")!)
                            .foregroundColor(appColor)
                    }
                    VStack(alignment: .leading) {
                        Text("warning_title".localized())
                            .font(.subheadline)
                            .bold()
                            .foregroundColor(.red)
                        Text("warning_message".localized())
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("settings_tab".localized())
            .listStyle(InsetGroupedListStyle())
            .alert(isPresented: $showAlert) {
                Alert(title: Text(alertTitle.localized()), message: Text(alertMessage),
                      dismissButton: .default(Text("ok_button".localized())))
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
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
