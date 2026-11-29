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

    private var copy: Copy { Copy(chinese: viewModel.language == .chinese) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(copy("Reading language", "朗读语言"), selection: Binding(
                        get: { viewModel.language },
                        set: { viewModel.changeLanguage($0) }
                    )) {
                        ForEach(ReadingLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                } footer: {
                    Text(copy("Pick the language the book is written in.", "选择这本书所用的语言。"))
                }
                .listRowBackground(Theme.surface)

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(copy("Sound effect volume", "音效音量"))
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { viewModel.volume },
                                set: { viewModel.updateVolume($0) }
                            ), in: 0...1)
                            .tint(Theme.gold)
                            .accessibilityLabel(copy("Volume", "音量"))
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle(copy("Dim the screen", "调暗屏幕"), isOn: $dimWhileReading)
                        .tint(Theme.gold)
                    Toggle(copy("Show the words it hears", "显示听到的文字"), isOn: $showHeardWords)
                        .tint(Theme.gold)
                    Toggle(copy("Recognize speech on this phone", "在手机上识别语音"), isOn: $onDeviceRecognition)
                        .tint(Theme.gold)
                } header: {
                    Text(copy("While reading", "朗读时"))
                } footer: {
                    Text(copy(
                        "If your words keep appearing but a sound doesn't play, PageChime heard you but found no sound for it. If they stop appearing while you read, recognition is stuck and restarts by itself. Anything else that keeps a sound from playing (downloading, no internet, no sound for it yet) is explained under the words.\n\nSpeech on this phone is faster and steadier, and works without internet. Turn it off if words are often misheard. Applies from the next reading.",
                        "如果文字一直在出现但没有音效，说明听到了但没找到对应的音效；如果读的时候文字不再出现，说明识别卡住了，会自动重启。其他让音效没响的原因（正在下载、没有网络、还没有这个音效）会显示在文字下方。\n\n在手机上识别更快、更稳定，不联网也能用。如果经常听错，可以关闭。下次开始朗读时生效。"
                    ))
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle(copy("Use the pictures too", "也分析图画"), isOn: $analyzePictures)
                        .tint(Theme.gold)
                        .accessibilityIdentifier("analyzePicturesToggle")
                } header: {
                    Text(copy("Photographing the book", "拍书"))
                } footer: {
                    Text(copy(
                        "A small copy of each page photo is sent through the PageChime server to OpenAI, so sounds can come from the pictures too (rain that's drawn but not written). Neither keeps it. Turn this off to send only the words read on this phone.\n\nIf you photograph the barcode on the back, the book's sound plan is shared by its ISBN so the next family gets it ready-made: only which sounds go where, with the words as unreadable hashes. Never the text or the photos.",
                        "每页照片的缩小版会经 PageChime 服务器发给 OpenAI 分析，这样图里画了但字里没写的声音（比如下雨）也能配上。两边都不保存。关掉后只发送手机上识别出的文字。\n\n如果拍了封底条码，这本书的音效方案会按 ISBN 分享，下一个拍这本书的家庭可以直接用：只有哪里配什么音效，触发词只存不可读的哈希，不存文字和照片。"
                    ))
                }
                .listRowBackground(Theme.surface)

                Section {
                    Button(action: onShowGuide) {
                        Label(copy("How to use PageChime", "PageChime 使用指南"), systemImage: "sparkles")
                            .foregroundStyle(Theme.text)
                    }
                }
                .listRowBackground(Theme.surface)

                AccountSection(copy: copy)

                Section {
                    HStack {
                        Text(copy("Reading records", "朗读记录"))
                        Spacer()
                        Text(copy("\(recordCount) on this phone", "本机 \(recordCount) 次"))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("recordCount")
                    }
                    Button(copy("Delete all reading records", "删除全部朗读记录"), role: .destructive) {
                        confirmingDelete = true
                    }
                    .disabled(recordCount == 0)
                    .accessibilityIdentifier("deleteRecords")
                } header: {
                    Text(copy("Privacy", "隐私"))
                } footer: {
                    Text(copy(
                        "Your voice is never recorded. The words heard while reading, which sounds played and what you marked wrong are kept on this phone only, for up to 30 days, to make each book better here; they aren't uploaded. Page photos are read on this phone; a small copy is sent for analysis and not kept, unless you turn off \u{201C}Use the pictures too\u{201D}.",
                        "你的声音不会被录下。读书时听到的文字、响了哪些音效、你说不对的地方，只保存在这台手机上，最多 30 天，用来让这本书在这台手机上越读越好，不会上传。书页照片在手机上识别文字；缩小版会发去分析但不保存，可在上方关掉「也分析图画」。"
                    ))
                }
                .listRowBackground(Theme.surface)
                .confirmationDialog(copy("Delete all reading records?", "删除全部朗读记录？"), isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button(copy("Delete", "删除"), role: .destructive) {
                        viewModel.deleteReadingRecords()
                        recordCount = 0
                    }
                } message: {
                    Text(copy("Books and what you marked wrong in them stay.", "书和你在书里标的「不对」会保留。"))
                }

                Section {
                    NavigationLink {
                        DebugLogView(viewModel: viewModel)
                    } label: {
                        HStack {
                            Label(copy("Debug log", "调试日志"), systemImage: "ant")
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
            .navigationTitle(copy("Settings", "设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成")) { dismiss() }
                }
            }
        }
        // Family invites while Settings is open (stage G).
        .familyInvites(copy: copy, handlesLinks: false)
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
