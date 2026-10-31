import SwiftUI

/// The "Записи" tab: the calendar with the day timeline. The week/month list
/// lives on Home now. "+" opens the timeline's quick-create sheet at the next
/// free hour of the selected day.
struct ScheduleView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var model: ScheduleViewModel
    @State private var calendarSession = UUID()

    var body: some View {
        NavigationStack {
            ScheduleCalendarView()
                .id(calendarSession)
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(Strings.Schedule.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.timelineQuickCreate = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(Strings.Schedule.addAppointment)
                        .disabled(model.isDayClosed(model.scheduleDate))
                    }
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .task(id: BackendDate.day(model.scheduleDate)) {
            await model.loadDay(model.scheduleDate)
            await model.loadClosedDays()
        }
        .onChange(of: router.screen) { screen in
            // Each visit starts from today's timeline.
            if screen == .schedule { calendarSession = UUID() }
        }
    }
}

#Preview {
    ScheduleView().appEnvironment(AppDependencies())
}
