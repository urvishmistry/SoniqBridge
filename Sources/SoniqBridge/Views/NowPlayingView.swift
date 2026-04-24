import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if let track = appState.currentTrack, appState.playerState != .stopped {
                HStack(alignment: .center, spacing: 10) {
                    // Placeholder artwork square
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.2))
                        .frame(width: 44, height: 44)
                        .overlay {
                            Image(systemName: "music.note")
                                .foregroundStyle(.secondary)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(track.album)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if track.isAppleMusicCatalogTrack {
                        Text("ATMOS")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(hex: "#2A2418"))
                            .foregroundStyle(Color(hex: "#C8A96E"))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            } else {
                HStack {
                    Image(systemName: "music.note.list")
                        .foregroundStyle(.tertiary)
                    Text("Not playing")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 13))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
        }
    }
}
