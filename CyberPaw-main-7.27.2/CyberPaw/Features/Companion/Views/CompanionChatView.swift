import SwiftUI
import SVGKit

struct CompanionChatView: View {
    @ObservedObject var viewModel: CompanionChatViewModel
    @FocusState private var isMessageFieldFocused: Bool

    private let quickPrompts = [
        "What should I do next?",
        "Help me start",
        "Plan a short focus session"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.messages) { message in
                                ChatBubble(message: message)
                                    .id(message.id)
                            }
                            if viewModel.isSending {
                                ProgressView("CyberPaw is thinking")
                                    .padding()
                            }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isMessageFieldFocused = false
                    }
                    .onChange(of: viewModel.messages) { _, messages in
                        if let id = messages.last?.id {
                            withAnimation {
                                proxy.scrollTo(id, anchor: .bottom)
                            }
                        }
                    }
                }

                if viewModel.draftMessage.isEmpty && !viewModel.isSending {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickPrompts, id: \.self) { prompt in
                                Button(prompt) {
                                    send(prompt: prompt)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 8)
                }

                if !viewModel.availableStickers.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.availableStickers) { sticker in
                                Button {
                                    viewModel.selectedSticker = viewModel.selectedSticker?.id == sticker.id ? nil : sticker
                                } label: {
                                    StickerPickerPreview(sticker: sticker)
                                }
                                .buttonStyle(.bordered)
                                .tint(viewModel.selectedSticker?.id == sticker.id ? .accentColor : .secondary)
                                .accessibilityLabel(sticker.label)
                                .accessibilityHint("Double tap to attach this sticker")
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 6)
                }

                if viewModel.isListening {
                    HStack {
                        Label("CyberPaw is listening…", systemImage: "waveform")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Finish thought") {
                            viewModel.send(forceComplete: true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal)
                    .padding(.top, 6)
                }

                HStack(spacing: 10) {
                    TextField("Message CyberPaw", text: $viewModel.draftMessage, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .focused($isMessageFieldFocused)
                        .submitLabel(.send)
                        .onSubmit {
                            sendMessage()
                        }
                        .disabled(viewModel.isSending)

                    Button {
                        sendMessage()
                    } label: {
                        Image(systemName: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        viewModel.isSending
                            || (viewModel.draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && viewModel.selectedSticker == nil)
                    )
                    .accessibilityLabel("Send")
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("CyberPaw Chat")
            .task {
                await viewModel.loadStickers()
            }
            .alert("Chat Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isMessageFieldFocused = false
                    }
                }
            }
        }
    }

    private func sendMessage() {
        viewModel.send(forceComplete: false)
        isMessageFieldFocused = false
    }

    private func send(prompt: String) {
        viewModel.draftMessage = prompt
        sendMessage()
    }
}

private struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 40)
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
                if !message.text.isEmpty {
                    Text(message.text)
                }
                if let sticker = message.sticker {
                    StickerBubble(sticker: sticker)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(message.role == .user ? .white : .primary)
            .background(message.role == .user ? Color.accentColor : Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            if message.role == .cyberPaw {
                Spacer(minLength: 40)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct StickerBubble: View {
    let sticker: CompanionStickerDTO

    var body: some View {
        VStack(spacing: 4) {
            RemoteSVGImage(url: sticker.resolvedAssetURL)
                .frame(width: 88, height: 88)
            Text(sticker.label)
                .font(.caption2)
        }
        .accessibilityLabel(sticker.alt)
    }
}

private struct StickerPickerPreview: View {
    let sticker: CompanionStickerDTO

    var body: some View {
        HStack(spacing: 7) {
            RemoteSVGImage(url: sticker.resolvedAssetURL)
                .frame(width: 36, height: 36)

            Text(sticker.label)
                .font(.caption)
                .lineLimit(1)
        }
    }
}

private extension CompanionStickerDTO {
    var resolvedAssetURL: URL? {
        if let absolute = URL(string: assetURL), absolute.scheme != nil {
            return absolute
        }
        guard let rawBase = ProcessInfo.processInfo.environment["CYBERPAW_BACKEND_BASE_URL"],
              let base = URL(string: rawBase) else { return nil }
        return URL(string: assetURL, relativeTo: base)?.absoluteURL
    }
}

private struct RemoteSVGImage: View {
    let url: URL?

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                Image(systemName: "photo.badge.exclamationmark")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            await loadSVG()
        }
    }

    @MainActor
    private func loadSVG() async {
        image = nil
        failed = false
        guard let url else {
            failed = true
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode),
                  let rendered = SVGKImage(data: data)?.uiImage else {
                failed = true
                return
            }
            image = rendered
        } catch is CancellationError {
            return
        } catch {
            failed = true
        }
    }
}
