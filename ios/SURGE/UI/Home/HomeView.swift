import SwiftUI

struct HomeView: View {
    @State private var selectedMode: ActivityMode = .run
    @State private var selectedPersona: PersonaId = .hypeMan
    @State private var showingSession = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 40) {
                    header
                    modePicker
                    personaPicker
                    Spacer()
                    startButton
                }
                .padding(.top, 60)
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
            }
            .fullScreenCover(isPresented: $showingSession) {
                ActiveSessionView(mode: selectedMode, persona: selectedPersona)
            }
        }
    }

    // MARK: - Subviews

    private var header: some View {
        VStack(spacing: 4) {
            Text("SURGE")
                .font(.system(size: 42, weight: .black, design: .rounded))
                .foregroundStyle(.white)
            Text("Move. Match. Feel it.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mode")
                .font(.caption.uppercaseSmallCaps())
                .foregroundStyle(.white.opacity(0.4))
            HStack(spacing: 12) {
                ForEach(ActivityMode.allCases, id: \.self) { mode in
                    ModeTile(mode: mode, isSelected: selectedMode == mode)
                        .onTapGesture { selectedMode = mode }
                }
            }
        }
    }

    private var personaPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Persona")
                .font(.caption.uppercaseSmallCaps())
                .foregroundStyle(.white.opacity(0.4))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(PersonaId.allCases.filter { $0.isAvailableIn(selectedMode) }, id: \.self) { persona in
                        PersonaTile(persona: persona, isSelected: selectedPersona == persona)
                            .onTapGesture { selectedPersona = persona }
                    }
                }
            }
        }
    }

    private var startButton: some View {
        Button(action: { showingSession = true }) {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                Text("Start")
                    .fontWeight(.semibold)
            }
            .font(.title3)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(Color.white)
            .foregroundStyle(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }
}

// MARK: - Tiles

private struct ModeTile: View {
    let mode: ActivityMode
    let isSelected: Bool

    var icon: String {
        switch mode {
        case .run:   return "figure.run"
        case .cycle: return "figure.outdoor.cycle"
        case .drive: return "car"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.title2)
            Text(mode.rawValue.capitalized)
                .font(.caption.bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(isSelected ? Color.white : Color.white.opacity(0.08))
        .foregroundStyle(isSelected ? Color.black : Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .animation(.easeInOut(duration: 0.15), value: isSelected)
    }
}

private struct PersonaTile: View {
    let persona: PersonaId
    let isSelected: Bool

    var body: some View {
        Text(persona.rawValue.capitalized.replacingOccurrences(of: "_", with: " "))
            .font(.subheadline.bold())
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isSelected ? Color.white : Color.white.opacity(0.08))
            .foregroundStyle(isSelected ? Color.black : Color.white)
            .clipShape(Capsule())
            .animation(.easeInOut(duration: 0.15), value: isSelected)
    }
}
