import StoreKit
import SwiftUI

/// Language, volume and the developer log, out of the way of reading.
struct SettingsView: View {
    /// What leaves the phone while reading. Words heard on a page that
    /// wasn't photographed go to live analysis (not kept): say so.
    static func privacyFooter(improving: Bool) -> String {
        let copy = Copy()
        let kept = String(localized: "Your voice is never recorded. The words heard while reading, which sounds played and what you marked wrong are kept on this phone for up to 30 days.")
        let live = String(localized: "On a page that wasn't photographed (reading without a book, or a book with only its cover), the words heard are sent for analysis as you read and aren't kept.")
        let upload = improving
            ? String(localized: "With \u{201C}Improve books after reading\u{201D} on, a book's readings are uploaded when they need it (see above).")
            : String(localized: "Reading records aren't uploaded.")
        let photos = String(localized: "Page photos are read on this phone; a small copy is sent for analysis and not kept, unless you turn off \u{201C}Use the pictures too\u{201D}.")
        return [kept, live, upload, photos].joined(separator: String(localized: " "))
    }

    @ObservedObject var viewModel: ReadingSessionViewModel
    /// Opens the first-launch guide again.
    var onShowGuide: () -> Void = {}
    @ObservedObject var improver: BookImprover = .shared
    @State private var confirmingForget = false
    @State private var forgetResult: String?
    @AppStorage("dimWhileReading") private var dimWhileReading = true
    @AppStorage("onDeviceRecognition") private var onDeviceRecognition = true
    @AppStorage("showHeardWords") private var showHeardWords = true
    @AppStorage(ReadingSessionViewModel.analyzePicturesKey) private var analyzePictures = true
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var subscriptions = SubscriptionStore.shared
    @State private var showPaywall = false
    @State private var managingSubscription = false
    @State private var restoring = false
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
                    Picker(String(localized: "App language"), selection: Binding(
                        get: { AppLanguage.fixed },
                        set: { viewModel.fixAppLanguage($0) }
                    )) {
                        Text(String(localized: "Same as reading")).tag(String?.none)
                        ForEach(AppLanguage.all, id: \.self) { localization in
                            Text(AppLanguage.readingLanguage(for: localization).displayName).tag(String?.some(localization))
                        }
                    }
                } footer: {
                    Text(String(localized: "Pick the language the book is written in. The app's own text switches with it, unless you pick an app language of its own."))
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

                if improver.isAvailable {
                    improvementSection
                }

                subscriptionSection

                Section {
                    Button(action: onShowGuide) {
                        Label(String(localized: "How to use PageChime"), systemImage: "sparkles")
                            .foregroundStyle(Theme.text)
                    }
                }
                .listRowBackground(Theme.surface)

                AccountSection(copy: copy)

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
                    Link(String(localized: "Privacy Policy"), destination: PaywallView.privacyURL)
                        .accessibilityIdentifier("privacyPolicy")
                    Link(String(localized: "Help and Support"), destination: PaywallView.supportURL)
                        .accessibilityIdentifier("support")
                } header: {
                    Text(String(localized: "Privacy"))
                } footer: {
                    Text(Self.privacyFooter(improving: improver.settings.enabled))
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
            .sheet(isPresented: $showPaywall) { PaywallView(copy: copy, store: subscriptions) }
            .manageSubscriptionsSheet(isPresented: $managingSubscription)
            .onChange(of: managingSubscription) { _, open in
                if !open { Task { await subscriptions.refresh() } }
            }
            .navigationTitle(String(localized: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                }
            }
        }
        // Family invites while Settings is open (stage G).
        .familyInvites(copy: copy, handlesLinks: false)
    }
}

extension SettingsView {
    /// Post-reading improvement: on or off, how long uploads are kept,
    /// sharing, and deleting what was uploaded.
    var improvementSection: some View {
        Section {
            Toggle(String(localized: "Improve books after reading"), isOn: Binding(
                get: { improver.settings.enabled },
                set: { improver.setEnabled($0) }
            ))
            .tint(Theme.gold)
            .accessibilityIdentifier("improveToggle")
            if improver.settings.enabled {
                Picker(String(localized: "Keep uploaded words at most"), selection: Binding(
                    get: { improver.settings.retention },
                    set: { improver.setRetention($0) }
                )) {
                    ForEach(ImprovementSettings.Retention.allCases) { option in
                        Text(option.label(copy)).tag(option)
                    }
                }
                .accessibilityIdentifier("improveRetentionSetting")
                Toggle(String(localized: "Share improvements with other families"), isOn: Binding(
                    get: { improver.settings.share },
                    set: { improver.setShare($0) }
                ))
                .tint(Theme.gold)
                .accessibilityIdentifier("improveShareSetting")
                Text(sharingNote)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("improveShareNote")
            }
            Button(String(localized: "Delete uploaded readings"), role: .destructive) {
                confirmingForget = true
            }
            .accessibilityIdentifier("forgetUploads")
            if let forgetResult {
                Text(forgetResult).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        } header: {
            Text(String(localized: "Improve books after reading"))
        } footer: {
            Text(String(localized: "Sends a book's readings (the words heard, which sounds played, what you marked wrong, your rating) and its pages' words through the PageChime server to OpenAI, only when they need it: after you mark a sound wrong, give 1–3 stars, or when several sounds went wrong. The book comes back with better sounds and a new version. The uploaded words are deleted as soon as the book is improved (at the latest after the time you choose); the improved plan has no words and stays. Sharing sends only which sounds go where, as hashes, for books with a photographed barcode. Free: shared improvements aren't limited; without sharing, each book is improved up to \(subscriptions.freeImprovementsPerBook) times a month, \(subscriptions.freeImprovementsPerMonth) in all."))
        }
        .listRowBackground(Theme.surface)
        .confirmationDialog(String(localized: "Delete uploaded readings?"), isPresented: $confirmingForget, titleVisibility: .visible) {
            Button(String(localized: "Delete"), role: .destructive) {
                Task {
                    let done = await improver.forgetUploads()
                    forgetResult = done
                        ? String(localized: "Deleted from the server.")
                        : String(localized: "Couldn't reach the server. Try again later.")
                }
            }
        } message: {
            Text(String(localized: "Books waiting to be improved won't be. Improved sound plans stay: they have no words in them."))
        }
    }

    /// Free or subscribed, what's left this month, upgrade and restore.
    var subscriptionSection: some View {
        Section {
            if subscriptions.isSubscribedThroughFamily {
                HStack {
                    Text(String(localized: "PageChime Plus through your family"))
                    Spacer()
                    if let ms = subscriptions.plan?.subscription?.expiresAt {
                        let date = Date(timeIntervalSince1970: ms / 1000)
                        Text(String(localized: "until \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.locale)))"))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("subscriptionStatus")
            } else if subscriptions.isSubscribed {
                HStack {
                    Text(subscriptions.isInTrial ? String(localized: "Free trial") : String(localized: "Subscribed"))
                    Spacer()
                    if let date = subscriptions.renewsOrEnds {
                        Text(String(localized: "until \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.locale)))"))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("subscriptionStatus")
                Button(String(localized: "Manage subscription")) { managingSubscription = true }
                    .foregroundStyle(Theme.gold)
            } else {
                HStack {
                    Text(String(localized: "Free plan"))
                    Spacer()
                    if let left = subscriptions.freeScansLeft {
                        Text(String(localized: "\(left) of \(subscriptions.freeScansPerMonth) books left"))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("subscriptionStatus")
                Button(subscriptions.isEligibleForTrial ? String(localized: "Try PageChime Plus free for 7 days") : String(localized: "Upgrade")) {
                    showPaywall = true
                }
                .foregroundStyle(Theme.gold)
                .accessibilityIdentifier("upgrade")
            }
            Button(restoring ? String(localized: "Restoring…") : String(localized: "Restore purchases")) {
                restoring = true
                Task {
                    await subscriptions.restore()
                    restoring = false
                }
            }
            .disabled(restoring)
            .foregroundStyle(Theme.text)
            .accessibilityIdentifier("restorePurchases")
        } header: {
            Text(String(localized: "Subscription"))
        } footer: {
            Text(subscriptions.tooManyDevices
                ? String(localized: "This subscription is already used on too many phones. Sign out of it on one you no longer use, or contact us.")
                : String(localized: "Free: reading is never limited. Each month \(subscriptions.freeScansPerMonth) new books are analyzed with their pictures (then words only), and reading without photos has live analysis \(subscriptions.freeReadingsPerDay) times a day. Plus has no limits."))
        }
        .listRowBackground(Theme.surface)
    }
}

extension SettingsView {
    /// What the sharing switch does, and the thanks for what was shared.
    var sharingNote: String {
        let shared = viewModel.shelf.filter { ($0.sharedImprovements?.accepted ?? 0) > 0 }.count
        let thanks = shared > 0
            ? String(localized: " Your improvements are in the shared plans of \(shared) books. Thank you!")
            : ""
        return improver.settings.share
            ? String(localized: "A change goes into a book's shared plan once another family makes the same one, or when you marked that sound wrong yourself.") + thanks
            : String(localized: "Off: from now on your improvements stay yours. Ones already in shared plans stay there; they have no words in them.") + thanks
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
