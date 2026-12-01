import SwiftUI

/// "Make this book better next time": asked once, from the summary page
/// after a reading. Says what's uploaded, what the AI does with it, how long
/// it's kept and what's shared, before the family decides.
struct ImprovementSheet: View {
    let copy: Copy
    let settings: ImprovementSettings
    let onAnswer: (_ enable: Bool, _ retention: ImprovementSettings.Retention, _ share: Bool) -> Void

    @State private var retention: ImprovementSettings.Retention = .sevenDays
    @State private var share = true
    private var perBook: Int { SubscriptionStore.shared.freeImprovementsPerBook }
    private var perMonth: Int { SubscriptionStore.shared.freeImprovementsPerMonth }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "Make this book better next time"))
                        .font(Theme.serif(26, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(String(localized: "PageChime can learn from your readings: sounds that didn't play, played wrong or late, and pages it lost."))
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                item("arrow.up.doc", String(localized: "What's uploaded"), String(localized: "The words heard while reading, which sounds played and when, what you marked wrong, your rating, and the words of the book's pages. Never your voice or the photos."))
                item("sparkles", String(localized: "What the AI does"), String(localized: "The PageChime server has OpenAI compare the reading with the book and fix its sounds: adds what was missing, swaps what you marked wrong, picks earlier words for late sounds. The next time you open the book it uses the new plan, and the shelf shows its version."))
                item("clock", String(localized: "Only when needed"), String(localized: "Only after you mark a sound wrong, give 1–3 stars, or when it notices several problems. Otherwise the reading stays on this phone and adds up with the next ones."))

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Keep the uploaded words at most"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Picker(String(localized: "Keep for"), selection: $retention) {
                        ForEach(ImprovementSettings.Retention.allCases) { option in
                            Text(option.label(copy)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("improveRetention")
                    Text(String(localized: "Deleted from the server as soon as the book is improved, usually within a day; if it hasn't been by then, after this long. The improved sound plan has no words in it and stays."))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(isOn: $share) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "Share improvements with other families"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(String(localized: "For books with a photographed barcode: only which sounds go where, with the words as unreadable hashes. Never the text, what was heard, or photos."))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.gold)
                .accessibilityIdentifier("improveShare")

                Text(String(localized: "Free: improvements you share aren't limited. Without sharing (or for a book without a barcode), each book is improved up to \(perBook) times a month, \(perMonth) in all. You can change all of this in Settings."))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("improveFreeNote")
            }
            .padding(.horizontal, 22)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                Button(String(localized: "Turn on")) { onAnswer(true, retention, share) }
                    .buttonStyle(GoldButtonStyle(height: 54))
                    .accessibilityIdentifier("improveTurnOn")
                Button(String(localized: "Not now")) { onAnswer(false, retention, share) }
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("improveNotNow")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(Theme.night)
        }
        .background(Theme.night.ignoresSafeArea())
        .presentationDetents([.large])
        .onAppear {
            retention = settings.retention
            share = settings.share
        }
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.gold)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
