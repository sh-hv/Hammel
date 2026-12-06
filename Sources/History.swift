import SwiftUI

class SearchHistoryManager: ObservableObject {
    @Published var history: [String] = []
    private let key = "search_history"
    init() { load() }
    func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode([String].self, from: data) else { return }
        history = saved
    }
    func save() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    func add(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        history.removeAll { $0 == t }
        history.insert(t, at: 0)
        if history.count > 20 { history.removeLast() }
        save()
    }
    func remove(at offsets: IndexSet) {
        history.remove(atOffsets: offsets)
        save()
    }
    func clear() {
        history.removeAll()
        save()
    }
}

// MARK: - Search History View (FIXED for iOS 15)
struct SearchHistoryView: View {
    @ObservedObject var manager: SearchHistoryManager
    var onSelect: (String) -> Void
    @Environment(\.dismiss) var dismiss
    @Environment(\.appColor) var appColor
    
    var body: some View {
        NavigationView {
            List {
                if manager.history.isEmpty {
                    Text("no_history".localized())
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ForEach(manager.history, id: \.self) { item in
                        Button(action: {
                            onSelect(item)
                            dismiss()
                        }) {
                            HStack {
                                Image(systemName: item.hasPrefix("http") ? "link" : "person")
                                    .foregroundColor(appColor)
                                Text(item)
                                Spacer()
                            }
                        }
                        .foregroundColor(.primary)
                    }
                    .onDelete { manager.remove(at: $0) }
                }
            }
            .navigationTitle("quick_search".localized())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("close".localized()) { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("clear".localized()) { manager.clear() }
                        .foregroundColor(.red)
                        .disabled(manager.history.isEmpty)
                }
            }
        }
    }
}

