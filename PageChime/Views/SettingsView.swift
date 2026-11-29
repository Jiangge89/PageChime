import SwiftUI

/// Language, volume and the developer log, out of the way of reading.
struct SettingsView: View {
    @ObservedObject var viewModel: ReadingSessionViewModel
    /// Opens the first-launch guide again.
    var onShowGuide: () -> Void = {}
    @AppStorage("dimWhileReading") private var dimWhileReading = true
    @AppStorage("onDeviceRecognition") private var onDeviceRecognition = true
    @AppStorage("showHeardWords") private var showHeardWords = true
    @AppStorage(ReadingSessionViewModel.analyzePicturesKey) private var analyzePictures = true
    @Environment(\.dismiss) private var dismiss
    @State private var recordCount = 0
    @State private var confirmingDelete = false

    private var copy: Copy { Copy() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "Reading language"), selection: Binding(
                        get: { viewModel.language },
                        set: { viewModel.changeLanguage($0) }
                    )) {
                        ForEach(ReadingLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                } footer: {
                    Text(String(localized: "Pick the language the book is written in."))
                }
                .listRowBackground(Theme.surface)

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Sound effect volume"))
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { viewModel.volume },
                                set: { viewModel.updateVolume($0) }
                            ), in: 0...1)
                            .tint(Theme.gold)
                            .accessibilityLabel(String(localized: "Volume"))
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle(String(localized: "Dim the screen"), isOn: $dimWhileReading)
                        .tint(Theme.gold)
                    Toggle(String(localized: "Show the words it hears"), isOn: $showHeardWords)
                        .tint(Theme.gold)
                    Toggle(String(localized: "Recognize speech on this phone"), isOn: $onDeviceRecognition)
                        .tint(Theme.gold)
                } header: {
                    Text(String(localized: "While reading"))
                } footer: {
                    Text(String(localized: "If your words keep appearing but a sound doesn't play, PageChime heard you but found no sound for it. If they stop appearing while you read, recognition is stuck and restarts by itself. Anything else that keeps a sound from playing (downloading, no internet, no sound for it yet) is explained under the words.\n\nSpeech on this phone is faster and steadier, and works without internet. Turn it off if words are often misheard. Applies from the next reading."))
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle(String(localized: "Use the pictures too"), isOn: $analyzePictures)
                        .tint(Theme.gold)
                        .accessibilityIdentifier("analyzePicturesToggle")
                } header: {
                    Text(String(localized: "Photographing the book"))
                } footer: {
                    Text(String(localized: "A small copy of each page photo is sent through the PageChime server to OpenAI, so sounds can come from the pictures too (rain that's drawn but not written). Neither keeps it. Turn this off to send only the words read on this phone.\n\nIf you photograph the barcode on the back, the book's sound plan is shared by its ISBN so the next family gets it ready-made: only which sounds go where, with the words as unreadable hashes. Never the text or the photos."))
                }
                .listRowBackground(Theme.surface)

                Section {
                    Button(action: onShowGuide) {
                        Label(String(localized: "How to use PageChime"), systemImage: "sparkles")
                            .foregroundStyle(Theme.text)
                    }
                }
                .listRowBackground(Theme.surface)

                Section {
                    HStack {
                        Text(String(localized: "Reading records"))
                        Spacer()
                        Text(String(localized: "\(recordCount) on this phone"))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("recordCount")
                    }
                    Button(String(localized: "Delete all reading records"), role: .destructive) {
                        confirmingDelete = true
                    }
                    .disabled(recordCount == 0)
                    .accessibilityIdentifier("deleteRecords")
                } header: {
                    Text(String(localized: "Privacy"))
                } footer: {
                    Text(String(localized: "Your voice is never recorded. The words heard while reading, which sounds played and what you marked wrong are kept on this phone only, for up to 30 days, to make each book better here; they aren't uploaded. Page photos are read on this phone; a small copy is sent for analysis and not kept, unless you turn off \u{201C}Use the pictures too\u{201D}."))
                }
                .listRowBackground(Theme.surface)
                .confirmationDialog(String(localized: "Delete all reading records?"), isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button(String(localized: "Delete"), role: .destructive) {
                        viewModel.deleteReadingRecords()
                        recordCount = 0
                    }
                } message: {
                    Text(String(localized: "Books and what you marked wrong in them stay."))
                }

                Section {
                    NavigationLink {
                        DebugLogView(viewModel: viewModel)
                    } label: {
                        HStack {
                            Label(String(localized: "Debug log"), systemImage: "ant")
                            Spacer()
                            if !viewModel.analysisLogs.isEmpty {
                                Text("\(viewModel.analysisLogs.count)").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.night)
            .onAppear { recordCount = viewModel.readingRecords.count }
            .navigationTitle(String(localized: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                }
            }
        }
    }
}

/// How each stretch of reading was matched to sounds, and how long it took.
struct DebugLogView: View {
    @ObservedObject var viewModel: ReadingSessionViewModel

    var body: some View {
        List {
            if viewModel.analysisLogs.isEmpty {
                Text("No analysis yet").foregroundStyle(.secondary)
            } else {
                Section { stats }
                if !viewModel.transcript.isEmpty {
                    Section("Heard") {
                        Text(String(viewModel.transcript.suffix(160)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(viewModel.analysisLogs) { log in
                        row(log)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.night)
        .navigationTitle("Debug Log")
        .toolbar {
            if !viewModel.analysisLogs.isEmpty {
                Button("Clear", role: .destructive) { viewModel.clearLogs() }
            }
        }
    }

    private var stats: some View {
        let logs = viewModel.analysisLogs
        let average = logs.map(\.totalMs).reduce(0, +) / max(logs.count, 1)
        let cacheRate = Int(Double(logs.filter { $0.method == .cache }.count) / Double(max(logs.count, 1)) * 100)
        return HStack {
            badge("Avg", "\(average)ms", .secondary)
            badge("Cache", "\(cacheRate)%", .green)
            badge("LLM", "\(logs.filter { $0.method == .llm }.count)", .orange)
            badge("Page", "\(logs.filter { $0.method == .page }.count)", .purple)
            badge("KW", "\(logs.filter { $0.method == .keyword }.count)", .blue)
        }
    }

    private func badge(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ log: AnalysisLog) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(log.method.rawValue)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color(log.method))
                .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text("wait \(log.waitMs)ms + analysis \(log.analysisMs)ms = \(log.totalMs)ms")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(log.totalMs > 1000 ? .red : log.totalMs > 200 ? .orange : .secondary)
                if !log.soundIDs.isEmpty {
                    Text(log.soundIDs.joined(separator: ", "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.gold)
                }
                if let note = log.note {
                    Text(note)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(log.method == .error ? .red : .orange)
                        .lineLimit(2)
                }
                Text(log.inputText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private func color(_ method: AnalysisLog.Method) -> Color {
        switch method {
        case .cache: return .green
        case .llm: return .orange
        case .keyword: return .blue
        case .page: return .purple
        case .noMatch: return .gray
        case .error: return .red
        case .info: return .secondary
        }
    }
}
