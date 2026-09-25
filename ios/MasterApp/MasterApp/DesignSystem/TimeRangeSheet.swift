import SwiftUI
import UIKit

/// Bottom sheet with a From/To toggle and one full-width time wheel.
/// Two wheels side by side overflow the sheet (iOS falls back to compact
/// capsules and they paint over the title). End cannot be earlier than
/// start -- the To wheel's minimum tracks From, and if From is scrolled
/// past To, To jumps forward by 30 minutes.
struct TimeRangeSheet: View {
    let title: String
    let onSave: (Date, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var field: Field = .start

    private let minimumGapMinutes = 15

    private enum Field {
        case start, end
    }

    init(title: String, start: Date, end: Date, onSave: @escaping (Date, Date) -> Void) {
        self.title = title
        self.onSave = onSave
        _start = State(initialValue: Self.rounded(start))
        _end = State(initialValue: Self.rounded(end))
    }

    var body: some View {
        BottomSheetContainer(title: title) {
            VStack(spacing: Spacing.base) {
                HStack(spacing: Spacing.sm) {
                    fieldChip(.start, label: Strings.Registration.timeFrom, date: start)
                    fieldChip(.end, label: Strings.Registration.timeTo, date: end)
                }

                WheelTimePicker(
                    date: field == .start ? $start : $end,
                    minimumDate: field == .end ? minimumEnd : nil
                )
                .frame(maxWidth: .infinity)
                .frame(height: AppSheetHeight.timeWheel)

                PrimaryButton(title: Strings.Registration.done, style: .brand) {
                    onSave(start, end)
                    dismiss()
                }
            }
            .onChange(of: start) { newStart in
                if end <= newStart {
                    end = Self.addingMinutes(minimumGapMinutes * 2, to: newStart)
                }
            }
        }
        .preferredColorScheme(.light)
        .appSheetStyle(height: AppSheetHeight.timeRange)
    }

    private var minimumEnd: Date {
        Self.addingMinutes(minimumGapMinutes, to: start)
    }

    private func fieldChip(_ target: Field, label: String, date: Date) -> some View {
        let isSelected = field == target
        return Button {
            field = target
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                EyebrowText(text: label, color: isSelected ? AppColor.brand : AppColor.textMuted)
                Text(Self.timeFormatter.string(from: date))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(isSelected ? AppColor.brand : AppColor.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(isSelected ? AppColor.brandTint : AppColor.screenBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private static func addingMinutes(_ minutes: Int, to date: Date) -> Date {
        BookingCalendar.calendar.date(byAdding: .minute, value: minutes, to: date) ?? date
    }

    /// UIDatePicker with `minuteInterval` requires minutes that divide the interval.
    private static func rounded(_ date: Date, interval: Int = 15) -> Date {
        let calendar = BookingCalendar.calendar
        let minute = calendar.component(.minute, from: date)
        var hour = calendar.component(.hour, from: date)
        var rounded = Int((Double(minute) / Double(interval)).rounded()) * interval
        if rounded >= 60 {
            rounded = 0
            hour = (hour + 1) % 24
        }
        return calendar.date(bySettingHour: hour, minute: rounded, second: 0, of: date) ?? date
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

/// 15-minute step time wheel. Must be given the full sheet width -- a
/// squeezed UIDatePicker silently switches to compact capsules.
private struct WheelTimePicker: UIViewRepresentable {
    @Binding var date: Date
    var minimumDate: Date?

    func makeCoordinator() -> Coordinator {
        Coordinator(date: $date)
    }

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .time
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = 15
        picker.calendar = BookingCalendar.calendar
        picker.timeZone = BookingCalendar.calendar.timeZone
        picker.locale = Locale(identifier: "en_GB")
        picker.tintColor = UIColor(AppColor.brand)
        picker.setContentCompressionResistancePriority(.required, for: .vertical)
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.date = $date
        picker.minimumDate = minimumDate
        if abs(picker.date.timeIntervalSince(date)) > 1 {
            picker.setDate(date, animated: false)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIDatePicker, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? uiView.intrinsicContentSize.width, height: AppSheetHeight.timeWheel)
    }

    final class Coordinator: NSObject {
        var date: Binding<Date>

        init(date: Binding<Date>) {
            self.date = date
        }

        @objc func changed(_ sender: UIDatePicker) {
            date.wrappedValue = sender.date
        }
    }
}
