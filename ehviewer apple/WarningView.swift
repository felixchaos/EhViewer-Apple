import SwiftUI

struct WarningView: View {
    let onAccept: () -> Void
    let onReject: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(EhColor.danger)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)

                Text("本应用包含成人内容")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("startup-warning-title")

                Text("继续即确认已满 18 岁，并符合当地法定年龄要求。本应用是第三方客户端，不托管内容。")
                    .font(EhFont.body)
                    .foregroundStyle(EhColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    Button("拒绝", role: .cancel, action: onReject)
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("startup-warning-reject")

                    Button("同意并继续", action: onAccept)
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("startup-warning-accept")
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity)
            .background(EhColor.windowBackground)
        }
        .background(EhColor.windowBackground)
    }
}

#Preview {
    WarningView(onAccept: {}, onReject: {})
}
