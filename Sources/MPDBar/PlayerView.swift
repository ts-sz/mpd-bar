import AppKit
import MPDBarCore
import SwiftUI

/// Hover flag held by reference, so no view mutates its own stored state.
@MainActor
final class HoverState: ObservableObject {
    @Published var on = false
}

struct TransportButton: View {
    let symbol: String
    var primary = false
    var help = ""
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 17 : 13, weight: .semibold))
                .foregroundStyle(primary ? Color.white : Color.primary)
                .frame(width: primary ? 44 : 34, height: primary ? 44 : 34)
                .background(
                    Circle().fill(primary ? Color.accentColor : Color.primary.opacity(hover.on ? 0.10 : 0.0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { [hover] inside in hover.on = inside }
        .help(help)
    }
}

/// Round -/+ button next to the volume slider. Held down, it repeats (macOS 14+).
struct VolumeStepButton: View {
    let symbol: String
    let help: String
    let key: KeyEquivalent?
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        let base = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(hover.on ? 0.16 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { [hover] inside in hover.on = inside }
        .help(help)

        if let key {
            let shortcutted = base.keyboardShortcut(key, modifiers: [])
            if #available(macOS 14.0, *) {
                shortcutted.buttonRepeatBehavior(.enabled)
            } else {
                shortcutted
            }
        } else {
            if #available(macOS 14.0, *) {
                base.buttonRepeatBehavior(.enabled)
            } else {
                base
            }
        }
    }
}

/// Mute, -, slider, +, value. It observes `VolumeState` alone, so a drag or a click
/// redraws this row only.
struct VolumeRow: View {
    let m: AppModel
    @ObservedObject var vol: VolumeState
    let hasMute: Bool
    let muted: Bool
    let enabled: Bool
    let shortcutsActive: Bool

    var body: some View {
        HStack(spacing: 8) {
            if hasMute {
                let muteBtn = Button { Task { await m.toggleMute() } } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.fill").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(muted ? Color.red : Color.secondary)
                .help(muted ? "Unmute (M)" : "Mute (M)")
                if shortcutsActive {
                    muteBtn.keyboardShortcut("m", modifiers: [])
                } else {
                    muteBtn
                }
            } else {
                Image(systemName: "speaker.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VolumeStepButton(symbol: "minus", help: "Volume down \(AppModel.volumeStep) (Down arrow)",
                             key: shortcutsActive ? .downArrow : nil) { m.nudgeVolume(-AppModel.volumeStep) }
            Slider(value: $vol.value, in: 0...100, step: 1, onEditingChanged: { editing in
                if editing { m.beginVolumeDrag() } else { m.commitVolume(Int(vol.value.rounded())) }
            })
            .controlSize(.small)
            VolumeStepButton(symbol: "plus", help: "Volume up \(AppModel.volumeStep) (Up arrow)",
                             key: shortcutsActive ? .upArrow : nil) { m.nudgeVolume(AppModel.volumeStep) }
            Text("\(Int(vol.value.rounded()))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
        .disabled(!enabled)
    }
}

struct StationButton: View {
    let station: Station
    let active: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(active ? Color.accentColor : Color.primary.opacity(0.18))
                    .frame(width: 5, height: 5)
                Text(station.name)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(hover.on ? 0.09 : 0.045))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { [hover] inside in hover.on = inside }
        .help(station.name)
    }
}

struct PlayerView: View {
    @EnvironmentObject var m: AppModel
    @FocusState private var filterFocused: Bool
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    /// Single-key shortcuts are disabled while typing in the station filter field.
    private var singleKeyShortcuts: Bool { !m.showingFilter }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if m.hasMultipleProfiles {
                profileBar
            }

            // Now playing
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.15))
                    Image(nsImage: MenuBarIcon.image(m.iconBadge))
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 22, height: 20)
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.headline)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(m.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(m.isMuted ? Color.red : Color.secondary)
                        .lineLimit(1)
                        .help(m.subtitle)
                }
                Spacer(minLength: 0)
                if m.busy {
                    ProgressView().controlSize(.small)
                } else if m.copyableNowPlaying != nil {
                    Button { m.copyNowPlaying() } label: {
                        Image(systemName: m.copiedNowPlaying ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(m.copiedNowPlaying ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(m.copiedNowPlaying ? "Copied" : "Copy track / station title")
                }
            }

            // Transport
            HStack(spacing: 14) {
                Spacer()
                let prevBtn = TransportButton(symbol: "backward.fill", help: "Previous station ([)") {
                    Task { await m.step(-1) }
                }
                if singleKeyShortcuts {
                    prevBtn.keyboardShortcut("[", modifiers: [])
                } else {
                    prevBtn
                }

                TransportButton(symbol: "stop.fill", help: "Stop") { Task { await m.stop() } }

                let playBtn = TransportButton(
                    symbol: m.isPlaying ? "pause.fill" : "play.fill",
                    primary: true,
                    help: "Play / pause (Space)"
                ) {
                    Task { await m.togglePlay() }
                }
                if singleKeyShortcuts {
                    playBtn.keyboardShortcut(.space, modifiers: [])
                } else {
                    playBtn
                }

                let nextBtn = TransportButton(symbol: "forward.fill", help: "Next station (])") {
                    Task { await m.step(1) }
                }
                if singleKeyShortcuts {
                    nextBtn.keyboardShortcut("]", modifiers: [])
                } else {
                    nextBtn
                }
                Spacer()
            }

            VolumeRow(m: m, vol: m.vol, hasMute: m.status.muted != nil, muted: m.isMuted,
                      enabled: m.status.volume != nil, shortcutsActive: singleKeyShortcuts)

            Divider()

            HStack(spacing: 6) {
                Text(m.stations.isEmpty ? "STATIONS" : "STATIONS (\(m.stations.count))")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                if m.stations.count > 6 {
                    Button {
                        m.toggleFilter()
                        if m.showingFilter { filterFocused = true }
                    } label: {
                        Image(systemName: m.showingFilter ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(m.showingFilter ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: .command)
                    .help(m.showingFilter ? "Close filter" : "Filter stations (Command-F)")
                }
            }

            if m.showingFilter {
                HStack(spacing: 6) {
                    TextField("Filter stations", text: $m.stationFilter)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .focused($filterFocused)
                        .onAppear { filterFocused = true }
                    if !m.stationFilter.isEmpty {
                        Button { m.stationFilter = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear filter")
                    }
                }
                .onExitCommand { m.closeFilter() }
            }

            if m.stations.isEmpty {
                Text(m.stationsError ?? (m.stationsLoaded ? "No stations." : (m.error == nil ? "Loading..." : "No stations.")))
                    .font(.system(size: 12)).foregroundStyle(m.stationsError == nil ? Color.secondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let list = m.filteredStations
                if list.isEmpty {
                    Text("No station matches \"\(m.stationFilter)\".")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if list.count > 12 {
                    ScrollView {
                        stationGrid(list)
                            .padding(.trailing, 2)
                    }
                    .frame(maxHeight: 248)
                } else {
                    stationGrid(list)
                }
            }

            if let e = m.error {
                Text(e)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack(spacing: 12) {
                Text(m.activePlaylistName).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
                Spacer()
                Button { Task { await m.reloadStations() } } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Reload stations (Command-R)")
                Button { m.editSettings() } label: { Image(systemName: "gearshape") }
                    .keyboardShortcut(",", modifiers: .command)
                    .help("Settings (Command-,)")
                Button { m.quit() } label: {
                    Label("Quit", systemImage: "power").labelStyle(.titleAndIcon)
                }
                .keyboardShortcut("q", modifiers: .command)
                .help("Quit MPD Bar (Command-Q)")
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var profileBar: some View {
        let names = m.profiles.map(\.name)
        let binding = Binding<String>(
            get: { m.activeProfileName },
            set: { m.switchProfile(to: $0) }
        )
        if names.count <= 3 {
            Picker("Server", selection: binding) {
                ForEach(names, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Picker("Server", selection: binding) {
                    ForEach(names, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }
    }

    private func stationGrid(_ list: [Station]) -> some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(list) { s in
                StationButton(station: s, active: s.uri == m.status.currentURI) {
                    Task { await m.play(s) }
                }
            }
        }
    }
}
