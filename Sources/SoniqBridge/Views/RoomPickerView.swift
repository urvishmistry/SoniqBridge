import SwiftUI

struct RoomPickerView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ROOMS")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Spacer()
                if appState.isDiscovering {
                    ProgressView()
                        .scaleEffect(0.6)
                } else {
                    Button {
                        appState.rescanForDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if appState.discoveredGroups.isEmpty && !appState.isDiscovering {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "wifi.slash")
                            .foregroundStyle(.tertiary)
                        Text("No speakers found")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button("Rescan") { appState.rescanForDevices() }
                            .buttonStyle(.borderless)
                            .font(.system(size: 12))
                    }
                    Spacer()
                }
                .padding(.vertical, 16)
            } else {
                ForEach(appState.discoveredGroups) { group in
                    RoomRow(group: group, isSelected: appState.selectedGroup?.id == group.id)
                        .onTapGesture { appState.selectGroup(group) }
                }
            }
        }
    }
}

private struct RoomRow: View {
    let group: SonosGroup
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 1) {
                Text(group.name)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                if !group.members.isEmpty {
                    Text(group.members.map(\.name).joined(separator: ", "))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .background(isSelected ? Color.accentColor.opacity(0.08) : .clear)
    }
}
