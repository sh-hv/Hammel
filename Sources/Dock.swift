import SwiftUI

extension View {
    /// Liquid Glass on iOS 26 and later, a blurred material before that.
    @ViewBuilder
    func dockGlass() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            materialCapsule()
        }
        #else
        materialCapsule()
        #endif
    }

    private func materialCapsule() -> some View {
        background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }

    /// Leaves room under a scrolling screen for the floating dock.
    func dockSpace() -> some View { modifier(DockSpace()) }
}

private struct DockSpace: ViewModifier {
    @ObservedObject private var pm = PlayerManager.shared
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: pm.currentItem == nil ? 72 : 136)
        }
    }
}

struct Dock: View {
    @Binding var tab: Int
    let badge: Int
    @EnvironmentObject var localizer: Localizer
    @Namespace private var highlight

    var body: some View {
        VStack(spacing: 8) {
            MiniPlayerBar()
            HStack(spacing: 0) {
                item(0, "magnifyingglass", "search_tab")
                item(1, "arrow.down.circle.fill", "downloads_tab")
                item(2, "slider.horizontal.3", "settings_tab")
            }
            .padding(5)
            .dockGlass()
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    private func item(_ index: Int, _ icon: String, _ title: String) -> some View {
        let selected = tab == index
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { tab = index }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                    .scaleEffect(selected ? 1.1 : 1)
                    .overlay(alignment: .topTrailing) {
                        if index == 1 && badge > 0 {
                            Text("\(badge)")
                                .font(.caption2.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .background(Capsule().fill(Color.red))
                                .offset(x: 12, y: -4)
                        }
                    }
                Text(title.localized()).font(.caption2.weight(.medium))
            }
            .foregroundColor(selected ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    if selected {
                        Capsule().fill(Color.primary.opacity(0.12))
                            .matchedGeometryEffect(id: "tab", in: highlight)
                    }
                }
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
    }
}
