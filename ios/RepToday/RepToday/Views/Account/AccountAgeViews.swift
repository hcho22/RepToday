import SwiftUI

/// The words of the age rules (ADR-0026), one source for every screen that states them.
enum AgeRulesCopy {
    private static var phone: String { DeviceWording.current.phone }

    static let questionTitle = "How old are you?"
    /// Says why it is asked without saying which answer opens what.
    static let questionText = "We ask before you sign in. Your answer stays on this \(phone)."
    static let coachQuestionText = "We ask before you use the coach."
    static let questionContinue = "Continue"

    static let tooYoungTitle = "You don't need an account"
    static let tooYoungText = [
        "Rep Today accounts are for people 16 and over. Your plan, workouts and progress all work on this \(phone) without one.",
        "Already have an account and want it deleted? Contact us and we'll help.",
    ]
    static let contactUs = "Contact us"
    static let continueWithout = "Continue"

    /// Profile > Account and Settings, with no account linked.
    static let noAccountNote = "Accounts are for people 16 and over. Your plan, workouts and progress work on this \(phone) without one."

    /// An account already signed in whose recorded age is under 16.
    static let heldTitle = "Accounts are for people 16 and over"
    static let heldText = "Nothing is saving to your account now. Your plan and sessions stay on this \(phone), and you can keep training."
    static let heldChoice = "You can sign out and keep everything on this \(phone), or delete your account. Both are in Settings."
    static let heldOpenSettings = "Open Settings"
    static let heldNoteOpen = "Go to Profile"
    static let heldNoteLater = "Not now"
    static let heldSignOutFooter = "Signing out keeps your plan and sessions on this \(phone). Your account stays as it is until you delete it."
    static let heldSignOutMessage = "Your plan and sessions stay on this \(phone), and you keep training without an account. Accounts are for people 16 and over, so you won't be able to sign in again until then."

    static let coachTitle = "The coach is for people 18 and over"
    static let coachText = "Your workouts, plan and progress work just the same without it."
    static let coachPremiumKept = "Your Premium still includes goal plans, your own workouts, spoken coaching and the deeper view on the Progress tab."
    static let manageSubscription = "Manage subscription"
    static let premiumAdultsOnly = "Premium is for people 18 and over. Every daily session is free."
    static let restoredPremium = "Premium is on. Goal plans and the deeper view are on the Progress tab, and your own workouts are on Today."
}

/// The app's age question, where no age is known yet: the same stepper setup uses, unanswered until it is
/// pressed, and no way on without an answer.
struct AgeQuestionView: View {
    var text = AgeRulesCopy.questionText
    let onAnswer: (Int) -> Void
    @State private var age: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.mlg) {
            AccountScreenHeader(title: AgeRulesCopy.questionTitle, text: text)
            AgeStepper(age: $age)
            Button {
                if let age { onAnswer(age) }
            } label: {
                Text(AgeRulesCopy.questionContinue)
                    .font(Theme.Typography.button)
                    .frame(maxWidth: .infinity, minHeight: Theme.Spacing.buttonHeight)
            }
            .accentFilledButtonStyle()
            .disabled(age == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The age row setup and the age question share. It holds no answer until it is pressed, so nobody is
/// recorded as an age they never gave.
struct AgeStepper: View {
    @Binding var age: Int?

    var body: some View {
        LabeledStepper(
            label: "Age",
            value: $age,
            start: AgePolicy.questionStart,
            range: AgePolicy.answerRange,
            display: { "\($0) years" },
            spoken: { "\($0) years" }
        )
    }
}

/// Under 16: what works without an account, and how to have an existing one deleted.
struct AccountTooYoungView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.smd) {
            Text(AgeRulesCopy.tooYoungTitle)
                .cappedDisplayFont(size: 34)
                .foregroundStyle(Theme.Colors.text1)
                .keepsWordsWhole(AgeRulesCopy.tooYoungTitle)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ForEach(AgeRulesCopy.tooYoungText, id: \.self) { line in
                Text(line)
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.Colors.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Link(destination: LegalLinks.support) {
                InlineLinkLabel(title: AgeRulesCopy.contactUs, font: Theme.Typography.callout)
            }
            .accessibilityLabel(AgeRulesCopy.contactUs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The way on from the under-16 message: a full-size primary button.
struct ContinueWithoutAccountButton: View {
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isWorking {
                    ProgressView().tint(Theme.Colors.onAccent)
                } else {
                    Text(AgeRulesCopy.continueWithout)
                        .font(Theme.Typography.button)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Spacing.buttonHeight)
        }
        .accentFilledButtonStyle()
        .accessibilityLabel(AgeRulesCopy.continueWithout)
        .accessibilityHint("Uses Rep Today without an account")
    }
}
