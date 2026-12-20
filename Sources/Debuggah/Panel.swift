#if DEBUG
import AVKit
import SwiftUI

struct Panel: View {
    @ObservedObject var recorder: Recorder
    @Environment(\.dismiss) private var dismiss
    @State private var playing: Take?
    @State private var removal: Take?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $recorder.touches) {
                        Label("Show taps and swipes", systemImage: "hand.tap")
                    }
                    Toggle(isOn: $recorder.live) {
                        Label("Live review on Mac", systemImage: "laptopcomputer")
                    }
                }
                .disabled(recorder.phase != .idle)

                if let message = recorder.message {
                    Section { Label(message, systemImage: "info.circle").font(.callout) }
                }

                if recorder.takes.isEmpty && recorder.phase == .idle && recorder.message == nil {
                    Section {
                        ContentUnavailableView("No recordings yet", systemImage: "film.stack")
                            .padding(.vertical, 10)
                            .listRowBackground(Color.clear)
                    }
                } else if !recorder.takes.isEmpty {
                    Section("Recordings") {
                        ForEach(recorder.takes) { take in
                            HStack(spacing: 14) {
                                Button { playing = take } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "play.circle").font(.title2)
                                        VStack(alignment: .leading) {
                                            Text(take.date.formatted(date: .abbreviated, time: .shortened))
                                            Text(ByteCountFormatter.string(fromByteCount: take.bytes, countStyle: .file))
                                            if take.interrupted {
                                                Text("Interrupted · May be incomplete").foregroundStyle(.orange)
                                            }
                                        }.font(.subheadline)
                                        Spacer(minLength: 0)
                                    }
                                }
                                ShareLink(item: take.file) { Image(systemName: "square.and.arrow.up") }
                                    .accessibilityLabel("Share video")
                                Button(role: .destructive) { removal = take } label: { Image(systemName: "trash") }
                                    .accessibilityLabel("Delete video")
                            }
                            .buttonStyle(.borderless)
                            .tint(.primary)
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .safeAreaInset(edge: .bottom) {
                Button {
                    if recorder.phase == .active {
                        recorder.stop()
                    } else {
                        Task { await recorder.start() }
                    }
                } label: {
                    Group {
                        switch recorder.phase {
                        case .idle: Label("Start recording", systemImage: "record.circle")
                        case .requesting: Label("Waiting for permission", systemImage: "mic")
                        case .active: Label("Stop and save", systemImage: "stop.circle")
                        case .saving: Label("Saving video", systemImage: "square.and.arrow.down")
                        }
                    }
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .disabled(recorder.phase == .requesting || recorder.phase == .saving)
                .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                .tint(.red)
                .accessibilityIdentifier("debuggah.record")
                .padding(20)
            }
            .navigationTitle("Debuggah")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }
                .disabled(recorder.phase == .requesting) } }
            .interactiveDismissDisabled(recorder.phase == .requesting)
            .sheet(item: $playing) { selected in Playback(url: selected.file) }
            .alert("Delete this recording?", isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal) { take in
                Button("Delete", role: .destructive) { recorder.delete(take) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("This removes the video and its review clips from this device.") }
        }
    }
}

private struct Playback: View {
    @State private var player: AVPlayer
    @Environment(\.dismiss) private var dismiss
    init(url: URL) { _player = State(initialValue: AVPlayer(url: url)) }

    var body: some View {
        NavigationStack {
            VideoPlayer(player: player)
                .onAppear { player.play() }
                .onDisappear { player.pause() }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
#endif
