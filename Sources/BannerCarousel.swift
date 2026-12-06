import SwiftUI
import CryptoKit

/// Loads the banners that were encrypted at build time (see scripts/banners.swift).
/// A banner that cannot be decrypted (modified or corrupted) is simply skipped.
enum BannerStore {
    static func load(set: String) -> [UIImage] {
        guard BannerKey.isValid else { return [] }
        let key = SymmetricKey(data: BannerKey.data)
        var out: [UIImage] = []
        for i in 1...12 {
            guard let url = Bundle.main.url(forResource: "\(set)_\(i)", withExtension: "bin") else { break }
            guard let data = try? Data(contentsOf: url),
                  let box = try? AES.GCM.SealedBox(combined: data),
                  let plain = try? AES.GCM.open(box, using: key),
                  let img = UIImage(data: plain) else { continue }
            out.append(img)
        }
        return out
    }
}

private struct BannerWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Offline banner slider. Measures the width really available (not the screen width), so it also works
/// on iPad, in landscape and in Split View:
///   width < 600pt  -> iPhone set (16:9)
///   width >= 600pt -> iPad set (3:1), max width 900pt, centered
/// If the chosen set has no images the other set is used.
struct BannerCarousel: View {
    @EnvironmentObject var localizer: Localizer
    @Environment(\.appColor) var appColor
    @State private var availableWidth: CGFloat = 0
    @State private var images: [UIImage] = []
    @State private var usedSet = "iphone"
    @State private var loadedFor = ""
    @State private var index = 0
    private let timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()
    private let telegram = URL(string: "https://t.me/ipaarab")!

    private var wantedSet: String { availableWidth >= 600 ? "ipad" : "iphone" }

    var body: some View {
        VStack(spacing: 0) {
            if availableWidth > 0, !images.isEmpty {
                let wide = usedSet == "ipad"
                let margin: CGFloat = 16
                let bw = min(availableWidth - margin * 2, wide ? 900 : 640)
                let bh = wide ? bw / 3 : bw * 9 / 16
                ZStack(alignment: .bottom) {
                    TabView(selection: $index) {
                        ForEach(images.indices, id: \.self) { i in
                            ZStack(alignment: .bottomLeading) {
                                Image(uiImage: images[i])
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: bw, height: bh)
                                    .clipped()
                                if i == 0 {
                                    Link(destination: telegram) {
                                        Text("click_here".localized())
                                            .font(.footnote.bold())
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(appColor)
                                            .clipShape(Capsule())
                                    }
                                    .padding(12)
                                }
                            }
                            .tag(i)
                        }
                    }
                    .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))

                    if images.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(images.indices, id: \.self) { i in
                                Circle()
                                    .fill(i == index ? Color.white : Color.white.opacity(0.45))
                                    .frame(width: 7, height: 7)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }
                .frame(width: bw, height: bh)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            }
        }
        .frame(maxWidth: .infinity)
        .background(GeometryReader { g in Color.clear.preference(key: BannerWidthKey.self, value: g.size.width) })
        .onPreferenceChange(BannerWidthKey.self) { w in
            if abs(w - availableWidth) > 0.5 { availableWidth = w }
        }
        .onChange(of: wantedSet) { _ in loadIfNeeded() }
        .onChange(of: availableWidth) { _ in loadIfNeeded() }
        .onReceive(timer) { _ in
            guard images.count > 1 else { return }
            withAnimation { index = (index + 1) % images.count }
        }
    }

    private func loadIfNeeded() {
        guard availableWidth > 0, loadedFor != wantedSet else { return }
        let want = wantedSet
        loadedFor = want
        DispatchQueue.global(qos: .userInitiated).async {
            var set = want
            var imgs = BannerStore.load(set: set)
            if imgs.isEmpty { set = (want == "ipad") ? "iphone" : "ipad"; imgs = BannerStore.load(set: set) }
            DispatchQueue.main.async {
                guard loadedFor == want else { return }
                usedSet = set
                images = imgs
                index = 0
            }
        }
    }
}
