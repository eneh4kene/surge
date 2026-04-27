import SwiftUI

struct ActiveSessionView: View {
    let mode: ActivityMode
    let persona: PersonaId

    @Environment(\.dismiss) private var dismiss
    @State private var machine: SessionMachine?
    @State private var context = SessionContext()
    @State private var showEndConfirmation = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let machine {
                sessionContent(machine: machine)
            } else {
                loadingView
            }
        }
        .task { await bootSession() }
        .onDisappear { machine?.send(.end) }
        .alert("End session?", isPresented: $showEndConfirmation) {
            Button("End", role: .destructive) {
                machine?.send(.end)
                dismiss()
            }
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: - Session content

    @ViewBuilder
    private func sessionContent(machine: SessionMachine) -> some View {
        VStack(spacing: 0) {
            topBar(machine: machine)
            Spacer()
            bpmDisplay
            Spacer()
            speedDisplay
            if !context.lastHypeLine.isEmpty { hypeLineDisplay }
            Spacer()
            bottomBar(machine: machine)
        }
        .padding(.horizontal, 24)
        .padding(.top, 56)
        .padding(.bottom, 40)
    }

    private func topBar(machine: SessionMachine) -> some View {
        HStack {
            Button(action: { showEndConfirmation = true }) {
                Image(systemName: "xmark")
                    .font(.title3.bold())
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Text(context.elapsedFormatted)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    private var bpmDisplay: some View {
        VStack(spacing: 4) {
            Text("\(context.currentBpm)")
                .font(.system(size: 96, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .animation(.easeInOut(duration: 0.4), value: context.currentBpm)
            Text("BPM")
                .font(.caption.uppercaseSmallCaps())
                .foregroundStyle(.white.opacity(0.3))
        }
    }

    private var speedDisplay: some View {
        let speed = String(format: "%.1f", context.speedKmh)
        return VStack(spacing: 2) {
            Text(speed)
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            Text("km/h")
                .font(.caption.uppercaseSmallCaps())
                .foregroundStyle(.white.opacity(0.3))
        }
    }

    private var hypeLineDisplay: some View {
        Text(context.lastHypeLine)
            .font(.body.italic())
            .foregroundStyle(.white.opacity(0.7))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .animation(.easeInOut(duration: 0.5), value: context.lastHypeLine)
    }

    private func bottomBar(machine: SessionMachine) -> some View {
        HStack {
            gpsIndicator
            Spacer()
            if context.hypemanToggleAllowed {
                HypemanToggle(
                    isOn: context.hypemanActive,
                    isAllowed: true,
                    onToggle: { @MainActor enabled in
                        machine.send(.hypeToggle(enabled: enabled))
                        context.setHypemanActive(enabled)
                    }
                )
            }
            Spacer()
            nowPlayingMini
        }
    }

    private var gpsIndicator: some View {
        let color: Color = {
            switch context.gpsState {
            case .tracking:  return .green
            case .degraded:  return .yellow
            case .tunnel:    return .orange
            case .lost:      return .red
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("GPS")
                .font(.caption2.uppercaseSmallCaps())
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    private var nowPlayingMini: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(context.nowPlayingTitle)
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
            Text(context.nowPlayingArtist)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
                .lineLimit(1)
        }
    }

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .tint(.white)
            Text("Loading your session…")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    // MARK: - Boot

    @MainActor
    private func bootSession() async {
        let supabase    = SupabaseService.shared
        let audioEngine = SurgeAudioEngine()
        let hypeEngine  = HypemanEngine(supabase: supabase)
        hypeEngine.setPersona(persona)

        let m = await MainActor.run {
            SessionMachine(
                speedModule: SpeedInputModule(),
                audioEngine: audioEngine,
                hypemanEngine: hypeEngine
            )
        }

        let userId = supabase.currentUserId ?? "anonymous"
        machine = m
        m.send(.start(mode: mode, userId: userId))

        try? audioEngine.start()
    }
}
