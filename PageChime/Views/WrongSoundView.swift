import SwiftUI

/// A sound that just played, and what set it off, so the parent can say
/// it's wrong.
struct PlayedSound: Equatable, Identifiable {
    let id: UUID
    let soundID: String
    /// The words that set it off, when known.
    let trigger: String?
    let page: Int?
    let source: ReadingRecord.Source
}

/// "That's wrong": another sound for this place, or none. Reading carries on
/// underneath; the choice applies to this book on this phone.
struct WrongSoundView: View {
    let copy: Copy
    let sound: PlayedSound
    /// Sounds that might fit instead.
    let candidates: [String]
    /// Reading a book (the choice is kept), or without one (this reading only).
    let isBook: Bool
    let onReplace: (String) -> Void
    let onSilence: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(copy("“\(SoundName.display(sound.soundID))” is wrong?", "「\(SoundName.display(sound.soundID))」不对？"))
                    .font(Theme.serif(22, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(explanation)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if !candidates.isEmpty {
                    Text(copy("Another sound", "换一个"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(candidates, id: \.self) { id in
                            Button {
                                onReplace(id)
                                dismiss()
                            } label: {
                                Text(SoundName.display(id))
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .accessibilityIdentifier("replaceWith_\(id)")
                        }
                    }
                }

                Button(copy("No sound here", "这里不要声音")) {
                    onSilence()
                    dismiss()
                }
                .buttonStyle(OutlineButtonStyle())
                .accessibilityIdentifier("noSoundHere")

                Button(copy("Cancel", "取消")) { dismiss() }
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)

                Text(isBook
                    ? copy("Only this book changes, on this phone.", "只改这本书，只在这台手机上。")
                    : copy("Without a book this lasts for this reading only. Photograph the cover and it's remembered.",
                           "没有拍书，只在这次读书里有效。拍一下封面就能记住。"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.surfaceLow.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private var explanation: String {
        let place: String
        if let trigger = sound.trigger, !trigger.isEmpty {
            place = copy("It played at “\(trigger)”. ", "读到「\(trigger)」时响的。")
        } else {
            place = ""
        }
        return place + (isBook
            ? copy("Change it and this book plays your choice here. Reading doesn't stop.", "改了以后，这本书这里就按你选的来。读书不会停。")
            : copy("Reading doesn't stop.", "读书不会停。"))
    }
}
