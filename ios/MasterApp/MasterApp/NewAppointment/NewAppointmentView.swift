import SwiftUI

/// Booking creation screen, presented as a `.sheet` from `MainTabShell`
/// via `AppState.openNewAppointment()` -- reachable from Home, Schedule,
/// the Clients list, and a Client's own detail screen. Client and service
/// pickers reuse the app's existing mock data (the client roster from
/// Stage 5, the services list built during Registration) rather than
/// inventing a separate fixture -- so picking a client/service here
/// actually reflects what's registered elsewhere in the app.
struct NewAppointmentView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedClient: Client?
    @State private var selectedService: MockService?
    @State private var selectedDate = Date()
    @State private var selectedTimeSlot: String?
    @State private var remindClient = true
    @State private var repeatWeekly = false
    @State private var activeSheet: SheetKind?

    private enum SheetKind: Identifiable {
        case clientPicker
        case servicePicker
        case datePicker
        var id: Int { hashValue }
    }

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2
        return cal
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar

                Card {
                    VStack(spacing: 0) {
                        FormDisclosureRow(
                            label: Strings.NewAppointment.client,
                            value: selectedClient?.name ?? Strings.NewAppointment.clientPlaceholder,
                            isPlaceholder: selectedClient == nil
                        ) {
                            activeSheet = .clientPicker
                        }
                        CardRowDivider()
                        FormDisclosureRow(
                            label: Strings.NewAppointment.service,
                            value: selectedService.map { "\($0.name) · \($0.duration) · \($0.price)" } ?? Strings.NewAppointment.servicePlaceholder,
                            isPlaceholder: selectedService == nil
                        ) {
                            activeSheet = .servicePicker
                        }
                    }
                }
                .padding(.top, 12)

                dateSection
                    .padding(.top, 16)

                timeSection
                    .padding(.top, 16)

                togglesCard
                    .padding(.top, 16)

                summaryRow
                    .padding(.top, 16)

                PrimaryButton(title: Strings.NewAppointment.create, style: .dark) {
                    dismiss()
                }
                .padding(.top, 16)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .clientPicker:
                clientPickerSheet
            case .servicePicker:
                servicePickerSheet
            case .datePicker:
                datePickerSheet
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button(Strings.NewAppointment.cancel) {
                dismiss()
            }
            .font(.system(size: 13.5, weight: .medium))
            .foregroundColor(AppColor.textSecondary)

            Spacer()

            Text(Strings.NewAppointment.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AppColor.ink)

            Spacer()

            Text(Strings.NewAppointment.cancel)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(.clear)
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.sm)
    }

    // MARK: - Date

    private var dateStripDates: [Date] {
        (0..<4).compactMap { calendar.date(byAdding: .day, value: $0, to: Date()) }
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.NewAppointment.date)
            HStack(spacing: 8) {
                ForEach(dateStripDates, id: \.self) { date in
                    dateCell(date)
                }
                calendarCell
            }
        }
    }

    private func dateCell(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        return Button {
            selectedDate = date
        } label: {
            VStack(spacing: 4) {
                Text(Self.weekdayFormatter.string(from: date))
                    .font(.system(size: 10.5, weight: .semibold))
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 15, weight: .bold))
            }
            .foregroundColor(isSelected ? .white : AppColor.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? AppColor.brand : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var calendarCell: some View {
        Button {
            activeSheet = .datePicker
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .semibold))
                Text(Strings.NewAppointment.calendarCell)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundColor(AppColor.brand)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Time

    private var availableSlotCount: Int {
        NewAppointmentMocks.timeSlots.filter(\.isAvailable).count
    }

    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                EyebrowText(text: Strings.NewAppointment.time)
                Spacer()
                Text(Strings.NewAppointment.slotsFree(availableSlotCount, of: NewAppointmentMocks.timeSlots.count))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(AppColor.textSecondary)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(NewAppointmentMocks.timeSlots) { slot in
                    timeSlotCell(slot)
                }
            }
        }
    }

    private func timeSlotCell(_ slot: TimeSlot) -> some View {
        let isSelected = selectedTimeSlot == slot.time
        return Button {
            guard slot.isAvailable else { return }
            selectedTimeSlot = slot.time
        } label: {
            Text(slot.time)
                .font(.system(size: 13, weight: .semibold))
                .strikethrough(!slot.isAvailable)
                .foregroundColor(timeSlotForeground(slot, isSelected: isSelected))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isSelected ? AppColor.brand : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(!slot.isAvailable)
    }

    private func timeSlotForeground(_ slot: TimeSlot, isSelected: Bool) -> Color {
        if !slot.isAvailable { return AppColor.textMuted.opacity(0.5) }
        return isSelected ? .white : AppColor.ink
    }

    // MARK: - Toggles

    private var togglesCard: some View {
        Card {
            VStack(spacing: 14) {
                Toggle(isOn: $remindClient) {
                    Text(Strings.NewAppointment.remindClient)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(AppColor.ink)
                }
                .tint(AppColor.brand)
                Divider()
                    .background(AppColor.divider)
                Toggle(isOn: $repeatWeekly) {
                    Text(Strings.NewAppointment.repeatWeekly)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(AppColor.ink)
                }
                .tint(AppColor.brand)
            }
        }
    }

    // MARK: - Summary

    private var summaryRow: some View {
        HStack {
            Text(Strings.NewAppointment.total)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(AppColor.textSecondary)
            Text("· \(selectedService?.duration ?? "—")")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(AppColor.ink)
            Spacer()
            Text(selectedService?.price ?? "—")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(AppColor.ink)
        }
    }

    // MARK: - Sheets

    private var clientPickerSheet: some View {
        BottomSheetContainer(title: Strings.NewAppointment.clientSheetTitle) {
            ScrollView {
                VStack(spacing: Spacing.sm) {
                    ForEach(ClientMocks.all) { client in
                        SheetOptionRow(title: client.name, isSelected: selectedClient?.id == client.id) {
                            selectedClient = client
                            activeSheet = nil
                        }
                    }
                }
            }
        }
        .appSheetStyle(height: AppSheetHeight.optionList(rows: ClientMocks.all.count))
    }

    private var servicePickerSheet: some View {
        BottomSheetContainer(title: Strings.NewAppointment.serviceSheetTitle) {
            ScrollView {
                VStack(spacing: Spacing.sm) {
                    if appState.registrationDraft.services.isEmpty {
                        Text(Strings.NewAppointment.noServicesHint)
                            .font(.system(size: 13))
                            .foregroundColor(AppColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(appState.registrationDraft.services) { service in
                            SheetOptionRow(
                                title: "\(service.name) · \(service.duration) · \(service.price)",
                                isSelected: selectedService?.id == service.id
                            ) {
                                selectedService = service
                                activeSheet = nil
                            }
                        }
                    }
                }
            }
        }
        .appSheetStyle(
            height: AppSheetHeight.optionList(rows: max(appState.registrationDraft.services.count, 1))
        )
    }

    private var datePickerSheet: some View {
        BottomSheetContainer(title: Strings.NewAppointment.datePickerTitle) {
            VStack(spacing: Spacing.base) {
                DatePicker("", selection: $selectedDate, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(AppColor.brand)
                    .labelsHidden()

                PrimaryButton(title: Strings.NewAppointment.done, style: .brand) {
                    activeSheet = nil
                }
            }
        }
        .preferredColorScheme(.light)
        .appSheetStyle(height: AppSheetHeight.graphicalCalendar)
    }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "E"
        return formatter
    }()
}

#Preview {
    NewAppointmentView().environmentObject(AppState())
}
