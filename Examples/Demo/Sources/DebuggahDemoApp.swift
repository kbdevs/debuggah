import SwiftUI

#if DEBUG
import Debuggah
#endif

@main
struct DebuggahDemoApp: App {
    var body: some Scene {
        WindowGroup {
            DemoView()
                #if DEBUG
                .debuggah()
                #endif
        }
    }
}

private struct DemoView: View {
    @State private var tapCount = 0
    @State private var swipeCount = 0
    @State private var note = ""
    @State private var dragOffset = CGSize.zero
    @State private var dragStartOffset = CGSize.zero

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Try the basics")
                            .font(.largeTitle.bold())
                        Text("Tap, swipe, type, and drag.")
                            .foregroundStyle(.secondary)
                    }

                    sectionCard("Tap") {
                        HStack {
                            Label("Taps", systemImage: "hand.tap")
                            Spacer()
                            Text("\(tapCount)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("Add") { tapCount += 1 }
                                .buttonStyle(.borderedProminent)
                        }
                    }

                    sectionCard("Swipe") {
                        HStack {
                            Image(systemName: "arrow.left.and.right")
                                .foregroundStyle(.tint)
                            Text("Swipe this card")
                            Spacer()
                            Text("\(swipeCount)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 24)
                                .onEnded { value in
                                    if abs(value.translation.width) > abs(value.translation.height) {
                                        swipeCount += 1
                                    }
                                }
                        )
                    }

                    sectionCard("Type") {
                        TextField("Write a note", text: $note, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    }

                    sectionCard("Drag") {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(.quaternary)
                            Image(systemName: "circle.grid.3x3.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(.tint)
                                .offset(dragOffset)
                                .gesture(
                                    DragGesture()
                                        .onChanged {
                                            dragOffset = CGSize(
                                                width: dragStartOffset.width + $0.translation.width,
                                                height: dragStartOffset.height + $0.translation.height
                                            )
                                        }
                                        .onEnded { _ in dragStartOffset = dragOffset }
                                )
                        }
                        .frame(height: 132)
                        .overlay(alignment: .bottom) {
                            Text("Move the shape")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                    }

                    #if DEBUG
                    Button {
                        Debuggah.present()
                    } label: {
                        Label("Open Debuggah", systemImage: "ladybug")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    #endif
                }
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func sectionCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
    }
}
