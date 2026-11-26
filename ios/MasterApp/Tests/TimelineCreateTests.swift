import Foundation

/// Host-side checks of the timeline's quick-create sheet in the mock session: which minutes can be
/// picked, the free hour "+" opens on, a save that fails keeps the draft, and a save that works closes
/// it, shows the dark toast and drops the generic banner. Requests through the real BackendClient are
/// pinned in BackendTransportTests.
@main
struct TimelineCreateTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() async throws {
        let calendar = BookingCalendar.calendar
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let emptyDay = calendar.date(byAdding: .day, value: 5, to: today)!
        func at(_ day: Date, _ minute: Int) -> Date { BookingCalendar.date(on: day, minute: minute)! }

        let state = AppDependencies()
        state.profile.draft.selectedWeekdays = Set(0...6)
        let cut = MockService(name: "Cut", duration: "1 ч", price: "9 000 ₸")
        state.profile.draft.services = [cut]
        let model = state.scheduleViewModel
        let schedule = state.scheduleStore
        let newAppointment = state.newAppointmentStore
        let bookings = state.bookingsStore
        let breaks = state.breaksStore
        let client = ClientMocks.all[0]
        let lunch = "\(L("timeline.conflictBreak")) 14:00–15:00"

        // Conflicts: a booking, a break and the regular lunch break, with their labels.
        check(model.timelineConflicts(on: tomorrow, start: 600, end: 630).isEmpty, "A free time has no conflicts")
        check(newAppointment.createBookings(client: client, services: [BookingService(name: "Test service", minutes: 30, price: 1000)],
                                            starts: [at(tomorrow, 600)], note: "", remindClient: false), "A booking is created")
        newAppointment.clearPendingReveal()
        check(model.timelineConflicts(on: tomorrow, start: 615, end: 645) == ["\(client.name) 10:00–10:30"], "A booking is a conflict, labelled with the client and its time")
        check(model.timelineConflicts(on: tomorrow, start: 630, end: 660).isEmpty, "A time right after a booking is free")
        check(model.timelineConflicts(on: tomorrow, start: 825, end: 855) == [lunch], "The regular lunch break is a conflict")
        check(schedule.addBreak(start: at(tomorrow, 720), minutes: 120) && schedule.addBreak(start: at(tomorrow, 900), minutes: 300), "Breaks take the afternoon")
        check(model.timelineConflicts(on: tomorrow, start: 720, end: 735) == ["\(L("timeline.conflictBreak")) 12:00–14:00"], "A break is a conflict, labelled as a break")

        // Past minutes cannot be booked.
        check(model.timelineIsPast(today, minute: 0) && !model.timelineIsPast(tomorrow, minute: 600), "Minutes before now are past, later days are not")

        // "+" opens on the first free hour from 12:00, else the first free hour of the day.
        check(model.firstFreeTimelineStart(on: emptyDay) == 720, "A free day opens on 12:00")
        check(model.firstFreeTimelineStart(on: tomorrow) == 630, "A full afternoon falls back to the first free morning hour")
        schedule.setDayClosed(tomorrow, closed: true)
        check(model.firstFreeTimelineStart(on: tomorrow) == nil, "A closed day has no free start")
        schedule.setDayClosed(tomorrow, closed: false)

        // Opening the draft: at most an hour, at most what is left of the day, at least a quarter.
        model.openTimelineDraft(day: at(tomorrow, 700), start: 780)
        check(model.timelineDraft == TimelineDraft(day: tomorrow, start: 780, minutes: 60), "A draft opens for an hour on the start of the day")
        model.openTimelineDraft(day: tomorrow, start: 1170)
        check(model.timelineDraft?.minutes == 30, "A draft is cut to what is left of the day")
        model.openTimelineDraft(day: tomorrow, start: 1195)
        check(model.timelineDraft?.minutes == 15, "A draft is at least a quarter of an hour")
        model.timelineDraft = nil

        // A save that fails keeps the draft open and shows nothing.
        SuccessBanner.reset()
        func keepsDraft(_ draft: TimelineDraft, asBreak: Bool, _ message: String) async {
            model.timelineDraft = draft
            let saved = await model.createFromTimeline(asBreak: asBreak)
            check(!saved && model.timelineDraft == draft && model.timelineDraft?.isSaving == false, message + ": the draft stays and is not saving")
            check(SuccessBanner.shown.isEmpty && newAppointment.appointmentNotice == nil && newAppointment.createdAppointmentToReveal == nil, message + ": no toast, no banner")
        }
        let breakCount = breaks.breaks.count, bookingCount = bookings.bookings.count
        await keepsDraft(TimelineDraft(day: tomorrow, start: 720, minutes: 30), asBreak: true, "A break on a taken time")
        await keepsDraft(TimelineDraft(day: tomorrow, start: 630, minutes: 60), asBreak: false, "A booking without a client")
        await keepsDraft(TimelineDraft(day: tomorrow, start: 630, minutes: 60, client: client, serviceIDs: [UUID()]), asBreak: false, "A booking with an unknown service")
        await keepsDraft(TimelineDraft(day: tomorrow, start: 600, minutes: 60, client: client, serviceIDs: [cut.id]), asBreak: false, "A booking on a taken time")
        check(breaks.breaks.count == breakCount && bookings.bookings.count == bookingCount, "Failed saves add nothing")

        // A booking that works: the sheet closes, the toast names the client and the service, the generic banner is dropped.
        let when = "\(TimelineFormat.shortDay(tomorrow)), 10:30 – 11:30"
        model.timelineDraft = TimelineDraft(day: tomorrow, start: 630, minutes: 60, client: client, serviceIDs: [cut.id])
        let saved = await model.createFromTimeline(asBreak: false)
        check(saved && model.timelineDraft == nil, "A saved booking closes the sheet")
        let created = bookings.bookings.last!
        check(created.start == at(tomorrow, 630) && created.clientName == client.name && created.minutes == 60 && created.price == 9000,
              "The booking has the draft's time, length and the service's price")
        check(!created.remindClient && created.note.isEmpty && created.bufferMinutes == 0 && created.discount == nil, "The booking does not remind the client (off by default) and has no note, break or discount")
        check(SuccessBanner.shown.count == 1, "One toast is shown")
        let toast = SuccessBanner.shown[0]
        check(toast.text == L("banner.appointmentAdded") && toast.subtitle == "\(client.name) · Cut · \(when)" && toast.dark && toast.action != nil,
              "The booking toast names the client, the service and the time")
        check(newAppointment.appointmentNotice == nil && newAppointment.createdAppointmentToReveal == nil && newAppointment.takeNotice() == nil,
              "The generic banner of the ordinary flow is dropped")

        // The toast's action reveals the new block.
        schedule.scheduleDate = today
        toast.action?()
        check(schedule.timelineHighlight == created.id && schedule.scheduleDate == created.start, "The toast's action lights the new block and shows its day")

        // Lengths of several services: they keep their own, the last ones absorb a changed duration.
        check(TimelineDraft.lengths([60, 30], total: 90) == [60, 30], "Services keep their lengths when the duration matches")
        check(TimelineDraft.lengths([60, 30], total: 120) == [60, 60], "A longer visit lengthens the last service")
        check(TimelineDraft.lengths([60, 30], total: 45) == [40, 5], "A shorter visit shortens from the end, at least 5 minutes each")
        check(TimelineDraft.lengths([], total: 60).isEmpty, "No services, no lengths")

        // A booking with two services sends both, in the picked order, with the draft's length.
        SuccessBanner.reset()
        let color = MockService(name: "Color", duration: "30 мин", price: "5 000 ₸")
        state.profile.draft.services = [cut, color]
        await keepsDraft(TimelineDraft(day: emptyDay, start: 900, minutes: 60, client: client, serviceIDs: [cut.id, UUID()]), asBreak: false,
                         "A booking with one unknown service among several")
        let brows = MockService(name: "Brows", duration: "15 мин", price: "2 000 ₸")
        let lashes = MockService(name: "Lashes", duration: "15 мин", price: "2 000 ₸")
        state.profile.draft.services = [cut, color, brows, lashes]
        let fourServices = TimelineDraft(day: emptyDay, start: 900, minutes: 15, client: client, serviceIDs: [cut.id, color.id, brows.id, lashes.id])
        check(fourServices.minimumMinutes == 20 && !fourServices.isLongEnough, "Four services need at least 20 minutes")
        await keepsDraft(fourServices, asBreak: false, "A visit shorter than 5 minutes per service")
        model.timelineDraft = TimelineDraft(day: emptyDay, start: 900, minutes: 90, client: client, serviceIDs: [color.id, cut.id])
        let pair = await model.createFromTimeline(asBreak: false)
        check(pair && model.timelineDraft == nil, "A booking with two services is saved")
        let twoServices = bookings.bookings.last!
        check(twoServices.services.map(\.id) == [color.id, cut.id] && twoServices.services.map(\.minutes) == [30, 60]
              && twoServices.minutes == 90 && twoServices.price == 14000, "Both services are booked in order with their lengths and prices")
        check(SuccessBanner.shown.first?.subtitle == "\(client.name) · Color, Cut · \(TimelineFormat.shortDay(emptyDay)), 15:00 – 16:30",
              "The toast lists both services")

        // A break that works closes the sheet and shows the dark toast.
        SuccessBanner.reset()
        model.timelineDraft = TimelineDraft(day: tomorrow, start: 690, minutes: 30)
        let breakSaved = await model.createFromTimeline(asBreak: true)
        check(breakSaved && model.timelineDraft == nil, "A saved break closes the sheet")
        check(breaks.breaks.contains { $0.start == at(tomorrow, 690) && $0.minutes == 30 }, "The break exists at the start")
        check(SuccessBanner.shown.count == 1, "One toast is shown for the break")
        let breakToast = SuccessBanner.shown[0]
        check(breakToast.text == L("banner.breakAdded") && breakToast.subtitle == "\(TimelineFormat.shortDay(tomorrow)), 11:30 – 12:00"
              && breakToast.dark && breakToast.action != nil, "The break toast is dark, with the day and time")
        print("Timeline create: queries, draft, failed and saved bookings and breaks, toast and banner passed")
    }
}
