import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings")
                .font(.system(size: 13, weight: .semibold))
                .padding(.bottom, 2)

            Divider()

            Toggle("Use Sonos Cloud API as fallback", isOn: $appState.useCloudAPIFallback)
                .font(.system(size: 12))

            if appState.useCloudAPIFallback {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sonos Account")
                            .font(.system(size: 12, weight: .medium))
                        Text(appState.isCloudAuthenticated ? "Connected" : "Not connected")
                            .font(.system(size: 11))
                            .foregroundStyle(appState.isCloudAuthenticated ? .green : .secondary)
                    }
                    Spacer()
                    Button(appState.isCloudAuthenticated ? "Sign Out" : "Connect") {
                        if appState.isCloudAuthenticated {
                            appState.signOutCloud()
                        } else {
                            appState.beginOAuthFlow()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
            }

            Divider()

            HStack {
                Text("SoniqBridge 1.0")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Done") { isPresented = false }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}
