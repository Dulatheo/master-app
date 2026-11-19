import SwiftUI

/// "When to send the reminder" as a menu row; [onLocked] runs instead of a change without Premium.
struct ReminderLeadPicker: View {
    let title: String
    @Binding var selection: ReminderLead
    var locked = false
    var onLocked: () -> Void = {}

    var body: some View {
        // Outside a Form or List a menu picker shows only the selected value, not its label:
        // the title is drawn above it, so long choices ("Вечером накануне (19:00)") keep one line.
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title)
                if locked { PremiumBadge() }
            }
            Picker(title, selection: Binding(get: { selection }, set: { value in if locked { onLocked() } else { selection = value } })) {
                ForEach(ReminderLead.allCases) { lead in Text(lead.title).tag(lead) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(AppColor.brand)
            .accessibilityLabel(locked ? title + ", " + Strings.Subscription.premiumBadge : title)
            .accessibilityIdentifier("reminder-lead")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Booking settings → the reminders' default time. Saves at once, like the toggles around it.
struct ReminderDefaultSection: View {
    @ObservedObject var store: ReminderSettingsStore
    /// The session that runs the saves: `isBusy` and `lastError` only.
    @ObservedObject var session: AuthSession
    @ObservedObject var subscription: SubscriptionStore
    let onLocked: () -> Void
    @State private var saveFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ReminderLeadPicker(title: Strings.Reminders.leadTitle,
                               selection: Binding(get: { store.lead },
                                                  set: { lead in Task { if !(await store.save(lead)) { saveFailed = true } } }),
                               locked: subscription.isLocked, onLocked: onLocked)
                .disabled(session.isBusy || !store.isLoaded)
            Text(Strings.Reminders.leadHint)
                .font(AppFont.bodySmall)
                .foregroundColor(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { await store.load() }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }
}

/// The new booking's reminder time: the master's default until another is picked ([choice] nil).
struct ReminderLeadChoice: View {
    @ObservedObject var store: ReminderSettingsStore
    @Binding var choice: ReminderLead?

    var body: some View {
        ReminderLeadPicker(title: Strings.Reminders.bookingLeadTitle, selection: Binding(get: { choice ?? store.lead }, set: { choice = $0 }))
            .task { await store.load() }
    }
}
