import SwiftUI

struct StatusBannerView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .frame(width: 7, height: 7)
                .foregroundStyle(dotColor)

            Text(appState.bridgeStatus.displayText)
                .font(.system(size: 11))
                .foregroundStyle(textColor)
                .lineLimit(1)

            Spacer()

            if case .cloudAuthRequired = appState.bridgeStatus {
                Button("Sign In") { appState.beginOAuthFlow() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .foregroundStyle(.blue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04))
    }

    private var dotColor: Color {
        switch appState.bridgeStatus {
        case .mirroring:                 return .green
        case .error, .cloudAuthRequired: return .red
        case .idle, .waitingForRoom:     return .secondary
        }
    }

    private var textColor: Color {
        appState.bridgeStatus.isError ? .red : .secondary
    }
}
