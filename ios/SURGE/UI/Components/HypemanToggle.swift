import SwiftUI

struct HypemanToggle: View {
    let isOn: Bool
    let isAllowed: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        Button(action: handleTap) {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "mic.fill" : "mic.slash.fill")
                    .font(.subheadline)
                Text(isOn ? "Hype On" : "Hype Off")
                    .font(.subheadline.bold())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isOn ? Color.white : Color.white.opacity(0.12))
            .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.5))
            .clipShape(Capsule())
        }
        .disabled(!isAllowed)
        .animation(.easeInOut(duration: 0.2), value: isOn)
    }

    private func handleTap() {
        onToggle(!isOn)
    }
}
