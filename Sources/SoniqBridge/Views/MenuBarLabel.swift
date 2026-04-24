import SwiftUI

struct MenuBarLabel: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "music.note")
                .imageScale(.medium)
            Circle()
                .frame(width: 6, height: 6)
                .foregroundStyle(statusColor)
        }
    }

    private var statusColor: Color {
        switch appState.bridgeStatus {
        case .mirroring:       return .green
        case .error, .cloudAuthRequired: return .red
        default:               return .secondary
        }
    }
}
