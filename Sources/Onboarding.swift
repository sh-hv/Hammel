import SwiftUI

struct OnboardingView: View {
    @Binding var hasSeenOnboarding: Bool
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer
    
    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(colors: [appColor.opacity(0.15), Color(.systemBackground)]), startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                Text("app_name".localized()).font(.largeTitle.bold()).foregroundColor(.primary)
                VStack(alignment: .leading, spacing: 28) {
                    featureRow(title: "onboarding_feature1_title".localized(), desc: "onboarding_feature1_desc".localized(), icon: "arrow.down.circle.fill")
                    featureRow(title: "onboarding_feature2_title".localized(), desc: "onboarding_feature2_desc".localized(), icon: "eye.slash.fill")
                    featureRow(title: "onboarding_feature3_title".localized(), desc: "onboarding_feature3_desc".localized(), icon: "checkmark.shield.fill")
                    featureRow(title: "onboarding_feature4_title".localized(), desc: "onboarding_feature4_desc".localized(), icon: "slider.horizontal.3")
                    featureRow(title: "onboarding_feature5_title".localized(), desc: "onboarding_feature5_desc".localized(), icon: "ellipsis.circle.fill")
                }
                .padding(.horizontal, 30)
                HStack(spacing: 10) {
                    Image(systemName: "lightbulb.fill").foregroundColor(appColor)
                    Text("onboarding_note".localized()).font(.subheadline).foregroundColor(.secondary)
                }
                .padding(.horizontal, 30).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14).fill(appColor.opacity(0.08)))
                Spacer()
                Button(action: { withAnimation { hasSeenOnboarding = true } }) {
                    Text("onboarding_continue".localized()).font(.headline).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 16).background(appColor).cornerRadius(20).shadow(color: appColor.opacity(0.4), radius: 10, y: 5)
                }
                .padding(.horizontal, 40).padding(.bottom, 30)
            }
        }
    }
    
    func featureRow(title: String, desc: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundColor(appColor).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundColor(.primary)
                Text(desc).font(.subheadline).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

