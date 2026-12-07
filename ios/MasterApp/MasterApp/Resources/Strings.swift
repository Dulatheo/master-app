import Foundation

/// All user-facing copy lives here, grouped by screen/section, instead of
/// being inlined in views. Every value is looked up from
/// `Resources/Localizable.xcstrings` (English/Russian/Kazakh) via
/// `NSLocalizedString`, which follows the device's Language & Region
/// setting automatically -- so nothing here needs to change when a new
/// language is added, only the catalog. `Localizable.xcstrings` itself is
/// generated from `/localization/strings.json` at the repo root (run
/// `tools/gen_localizable_xcstrings.py` after editing it) -- that JSON is
/// the single cross-platform source of truth for copy, meant to also back
/// an Android build sharing this repo later, so a translation only ever
/// needs to be edited in one place.
/// Not `private`: `RegistrationMocks` and `ClientMocks` also have a
/// handful of catalog-backed option lists (specializations, weekday
/// symbols, filter chip titles) and reuse this same lookup rather than
/// duplicating it.
func L(_ key: String) -> String {
    NSLocalizedString(key, tableName: "Localizable", bundle: .main, comment: "")
}

enum Strings {
    enum Support {
        static var intro: String { L("support.intro") }
        static var whatsapp: String { L("support.whatsapp") }
        static var email: String { L("support.email") }
        static var hoursLabel: String { L("support.hoursLabel") }
        static var faq: String { L("support.faq") }
        static var whatsappMessage: String { L("support.whatsappMessage") }
        static var emailSubject: String { L("support.emailSubject") }
        static var loadFailed: String { L("support.loadFailed") }
        static var openFailed: String { L("support.openFailed") }
        static var helpButton: String { L("support.helpButton") }
    }
    enum Push {
        static var bannerTitle: String { L("push.banner.title") }
        static var bannerText: String { L("push.banner.text") }
        static var openSettings: String { L("push.banner.openSettings") }
        static var close: String { L("push.banner.close") }
    }

    enum AppointmentCancellation {
        static var action: String { L("appointmentCancellation.action") }
        static var title: String { L("appointmentCancellation.title") }
        static var confirm: String { L("appointmentCancellation.confirm") }
        static var keep: String { L("appointmentCancellation.keep") }
        static func message(name: String) -> String {
            String(format: L("appointmentCancellation.message"), name)
        }
    }

    enum CalendarPicker {
        static var title: String { L("calendarPicker.title") }
        static var today: String { L("calendarPicker.today") }
        static var cancel: String { L("calendarPicker.cancel") }
        static var confirm: String { L("calendarPicker.confirm") }
        static var previousMonth: String { L("calendarPicker.previousMonth") }
        static var nextMonth: String { L("calendarPicker.nextMonth") }
    }

    enum Onboarding {
        static var slide1Title: String { L("onboarding.slide1Title") }
        static var slide1Body: String { L("onboarding.slide1Body") }
        static var slide2Title: String { L("onboarding.slide2Title") }
        static var slide2Body: String { L("onboarding.slide2Body") }
        static var slide3Title: String { L("onboarding.slide3Title") }
        static var slide3Body: String { L("onboarding.slide3Body") }
        static var slide4Title: String { L("onboarding.slide4Title") }
        static var slide4Body: String { L("onboarding.slide4Body") }
        static var slide5Title: String { L("onboarding.slide5Title") }
        static var slide5Body: String { L("onboarding.slide5Body") }
        static var slide6Title: String { L("onboarding.slide6Title") }
        static var slide6Body: String { L("onboarding.slide6Body") }
        static var next: String { L("onboarding.next") }
        static var start: String { L("onboarding.start") }
        static var haveAccount: String { L("onboarding.haveAccount") }
        static var signIn: String { L("onboarding.signIn") }
        static var skip: String { L("onboarding.skip") }

        static var illusColoring: String { L("onboarding.illusColoring") }
        static var illusBookingCreated: String { L("onboarding.illusBookingCreated") }
        static var illusInstaPosts: String { L("onboarding.illusInstaPosts") }
        static var illusInstaFollowers: String { L("onboarding.illusInstaFollowers") }
        static var illusInstaFollowing: String { L("onboarding.illusInstaFollowing") }
        static var illusInstaName: String { L("onboarding.illusInstaName") }
        static var illusInstaCategory: String { L("onboarding.illusInstaCategory") }
        static var illusInstaBio: String { L("onboarding.illusInstaBio") }
        static var illusInstaBooking: String { L("onboarding.illusInstaBooking") }
        static var illusInstaFollow: String { L("onboarding.illusInstaFollow") }
        static var illusInstaMessage: String { L("onboarding.illusInstaMessage") }
        static var illusReminderConfirm: String { L("onboarding.illusReminderConfirm") }
        static var illusReminderCancel: String { L("onboarding.illusReminderCancel") }
        static var illusReminderMessage: String { L("onboarding.illusReminderMessage") }
        static var illusAutoSend: String { L("onboarding.illusAutoSend") }
        static var illusDayTitle: String { L("onboarding.illusDayTitle") }
        static var illusDayCount: String { L("onboarding.illusDayCount") }
        static var illusHaircut: String { L("onboarding.illusHaircut") }
        static var illusStyling: String { L("onboarding.illusStyling") }
        static var illusHaircutStyling: String { L("onboarding.illusHaircutStyling") }
        static var illusFree: String { L("onboarding.illusFree") }
        static var illusProfit: String { L("onboarding.illusProfit") }
        static var illusNoShows: String { L("onboarding.illusNoShows") }
        static var illusClientStats: String { L("onboarding.illusClientStats") }
        static var illusNotes: String { L("onboarding.illusNotes") }
        static var illusCoolShades: String { L("onboarding.illusCoolShades") }
        static var illusEvery5Weeks: String { L("onboarding.illusEvery5Weeks") }
        static var illusVisitHistory: String { L("onboarding.illusVisitHistory") }
        static var illusLapsed: String { L("onboarding.illusLapsed") }
        static var illusPromoTitle: String { L("onboarding.illusPromoTitle") }
        static var illusPromoBody: String { L("onboarding.illusPromoBody") }
        static var illusLoyalDiscount: String { L("onboarding.illusLoyalDiscount") }
        /// The WhatsApp reminder text, split around the bold appointment time.
        static var illusReminder: (before: String, after: String) {
            let parts = L("onboarding.illusReminder").components(separatedBy: "%@")
            return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
        }
        /// Short month names, June to November.
        static var illusMonths: [String] { L("onboarding.illusMonths").components(separatedBy: ",") }

        static func doneTitle(name: String) -> String {
            name.isEmpty ? L("onboarding.doneTitle") : String(format: L("onboarding.doneTitleNamed"), name)
        }
        static var doneBody: String { L("onboarding.doneBody") }
        static var doneInvite: String { L("onboarding.doneInvite") }
        static var doneAddAppointment: String { L("onboarding.doneAddAppointment") }
        static var doneSchedule: String { L("onboarding.doneSchedule") }
    }

    enum Account {
        static var deleteButton: String { L("account.deleteButton") }
        static var deleteWarningTitle: String { L("account.deleteWarningTitle") }
        static var deleteWarningMessage: String { L("account.deleteWarningMessage") }
        static var deleteWarningConfirm: String { L("account.deleteWarningConfirm") }
        static var deleteCodeTitle: String { L("account.deleteCodeTitle") }
        static func deleteCodeSubtitle(phone: String) -> String { String(format: L("account.deleteCodeSubtitle"), phone) }
        static var deleteConfirm: String { L("account.deleteConfirm") }
    }

    enum Auth {
        static var appBadge: String { L("auth.appBadge") }

        static var phoneTitle: String { L("auth.phoneTitle") }
        static var phoneSubtitle: String { L("auth.phoneSubtitle") }
        static var phoneCountryCode: String { L("auth.phoneCountryCode") }
        static var phonePlaceholder: String { L("auth.phonePlaceholder") }

        static var feature1Title: String { L("auth.feature1Title") }
        static var feature1Subtitle: String { L("auth.feature1Subtitle") }
        static var feature2Title: String { L("auth.feature2Title") }
        static var feature2Subtitle: String { L("auth.feature2Subtitle") }
        static var feature3Title: String { L("auth.feature3Title") }
        static var feature3Subtitle: String { L("auth.feature3Subtitle") }

        static var termsNotice: String { L("auth.termsNotice") }
        static var getCode: String { L("auth.getCode") }

        static var back: String { L("auth.back") }
        static var codeTitle: String { L("auth.codeTitle") }
        static func codeSubtitle(phone: String) -> String { String(format: L("auth.codeSubtitle"), phone) }
        static func resendIn(seconds: Int) -> String {
            let clock = "0:" + String(format: "%02d", seconds)
            return String(format: L("auth.resendIn"), clock)
        }
        static var resendNow: String { L("auth.resendNow") }
        static var confirm: String { L("auth.confirm") }
    }

    enum Registration {
        static var back: String { L("registration.back") }
        static var next: String { L("registration.next") }
        static var done: String { L("registration.done") }
        static var cancel: String { L("registration.cancel") }
        static var add: String { L("registration.add") }

        // About you
        static var aboutYouTitle: String { L("registration.aboutYouTitle") }
        static var photoTitle: String { L("registration.photoTitle") }
        static var photoSubtitle: String { L("registration.photoSubtitle") }
        static var photoUpload: String { L("registration.photoUpload") }
        static var photoChange: String { L("registration.photoChange") }
        static var firstName: String { L("registration.firstName") }
        static var firstNamePlaceholder: String { L("registration.firstNamePlaceholder") }
        static var lastName: String { L("registration.lastName") }
        static var lastNamePlaceholder: String { L("registration.lastNamePlaceholder") }
        static var dateOfBirth: String { L("registration.dateOfBirth") }
        static var email: String { L("registration.email") }
        static var emailPlaceholder: String { L("registration.emailPlaceholder") }

        // My work
        static var myWorkTitle: String { L("registration.myWorkTitle") }
        static var myWorkSubtitle: String { L("registration.myWorkSubtitle") }
        static var specialization: String { L("registration.specialization") }
        static var specializationPlaceholder: String { L("registration.specializationPlaceholder") }
        static var yearsOfExperience: String { L("registration.yearsOfExperience") }

        static var specializationSheetTitle: String { L("registration.specializationSheetTitle") }
        static var specializationSheetSubtitle: String { L("registration.specializationSheetSubtitle") }
        static var addCustomOption: String { L("registration.addCustomOption") }
        static var customSpecializationTitle: String { L("registration.customSpecializationTitle") }
        static var customSpecializationPlaceholder: String { L("registration.customSpecializationPlaceholder") }

        // Workplace
        static var workplaceTitle: String { L("registration.workplaceTitle") }
        static var workplaceSubtitle: String { L("registration.workplaceSubtitle") }
        static var city: String { L("registration.city") }
        static var cityPlaceholder: String { L("registration.cityPlaceholder") }
        static var address: String { L("registration.address") }
        static var addressPlaceholder: String { L("registration.addressPlaceholder") }
        static var apartment: String { L("registration.apartment") }
        static var apartmentPlaceholder: String { L("registration.apartmentPlaceholder") }
        static var floor: String { L("registration.floor") }
        static var entrance: String { L("registration.entrance") }
        static var dashPlaceholder: String { L("registration.dashPlaceholder") }
        static var additionalInfo: String { L("registration.additionalInfo") }
        static var additionalInfoPlaceholder: String { L("registration.additionalInfoPlaceholder") }

        // My services
        static var myServicesTitle: String { L("registration.myServicesTitle") }
        static var myServicesSubtitle: String { L("registration.myServicesSubtitle") }
        static var noServicesTitle: String { L("registration.noServicesTitle") }
        static var noServicesSubtitle: String { L("registration.noServicesSubtitle") }
        static var addService: String { L("registration.addService") }

        // Add service
        static var addServiceTitle: String { L("registration.addServiceTitle") }
        static var service: String { L("registration.service") }
        static var servicePlaceholder: String { L("registration.servicePlaceholder") }
        static var duration: String { L("registration.duration") }
        static var price: String { L("registration.price") }
        static var currency: String { L("registration.currency") }
        static var saveService: String { L("registration.saveService") }

        static var serviceSheetTitle: String { L("registration.serviceSheetTitle") }
        static func serviceSheetSubtitle(specialization: String) -> String {
            String(format: L("registration.serviceSheetSubtitle"), specialization)
        }
        static var serviceSheetSubtitleNoSpec: String { L("registration.serviceSheetSubtitleNoSpec") }
        static var customServiceTitle: String { L("registration.customServiceTitle") }
        static var customServicePlaceholder: String { L("registration.customServicePlaceholder") }
        static var customDuration: String { L("registration.customDuration") }
        static var customDurationTitle: String { L("registration.customDurationTitle") }
        static var hours: String { L("registration.hours") }
        static var minutes: String { L("registration.minutes") }

        // Working hours
        static var workingHoursTitle: String { L("registration.workingHoursTitle") }
        static var workingHoursSubtitle: String { L("registration.workingHoursSubtitle") }
        static var workingHours: String { L("registration.workingHours") }
        static var breakTime: String { L("registration.breakTime") }
        static var timeFrom: String { L("registration.timeFrom") }
        static var timeTo: String { L("registration.timeTo") }
        static var hoursLaterHint: String { L("registration.hoursLaterHint") }
        static var customDayHours: String { L("registration.customDayHours") }
        static var customDayHoursHint: String { L("registration.customDayHoursHint") }
    }

    enum Media {
        static var chooseSource: String { L("media.chooseSource") }
        static var takePhoto: String { L("media.takePhoto") }
        static var chooseFromLibrary: String { L("media.chooseFromLibrary") }
        static var cancel: String { L("media.cancel") }
    }

    enum Home {
        static var greeting: String { L("home.greeting") }
        static var clientsStat: String { L("home.clientsStat") }
        static var untilVisitStat: String { L("home.untilVisitStat") }
        static var minutes: String { L("home.minutes") }

        static var newRequest: String { L("home.newRequest") }
        static var confirm: String { L("home.confirm") }
        static var decline: String { L("home.decline") }

        static var todayAppointments: String { L("home.todayAppointments") }
        static var all: String { L("home.all") }
        static func moreToday(count: Int, time: String) -> String {
            String(format: L("home.moreToday"), count, time)
        }

        static var emptyTitle: String { L("home.emptyTitle") }
        static var emptySubtitle: String { L("home.emptySubtitle") }
        static var shareLink: String { L("home.shareLink") }
        static var showQRCode: String { L("home.showQRCode") }

        static var addClient: String { L("home.addClient") }
    }

    enum Appointment {
        static var clientConfirmed: String { L("appointment.clientConfirmed") }
        static var additionalInfo: String { L("appointment.additionalInfo") }
        static var more: String { L("appointment.more") }
    }

    enum Schedule {
        static var displayMode: String { L("schedule.displayMode") }
        static var listMode: String { L("schedule.listMode") }
        static var calendarMode: String { L("schedule.calendarMode") }
        static var appointmentDetails: String { L("schedule.appointmentDetails") }
        static var previousWeek: String { L("schedule.previousWeek") }
        static var nextWeek: String { L("schedule.nextWeek") }
        static var previousDay: String { L("schedule.previousDay") }
        static var nextDay: String { L("schedule.nextDay") }
        static var previousMonths: String { L("schedule.previousMonths") }
        static var nextMonths: String { L("schedule.nextMonths") }
        static var title: String { L("schedule.title") }
        static var week: String { L("schedule.week") }
        static var month: String { L("schedule.month") }
        static var breakLabel: String { L("schedule.breakLabel") }

        static var noAppointmentsTitle: String { L("schedule.noAppointmentsTitle") }
        static var noAppointmentsSubtitle: String { L("schedule.noAppointmentsSubtitle") }

        static func appointmentsCount(_ count: Int) -> String {
            count == 1 ? L("schedule.appointmentsCountOne") : String(format: L("schedule.appointmentsCountOther"), count)
        }

        static var addAppointment: String { L("schedule.addAppointment") }
        static var addBreak: String { L("schedule.addBreak") }
        static var cancelDay: String { L("schedule.cancelDay") }

        static var durationPickerLabel: String { L("schedule.durationPickerLabel") }
        static var startPickerLabel: String { L("schedule.startPickerLabel") }
        static var noFreeTimeForBreak: String { L("schedule.noFreeTimeForBreak") }
        static var addBreakTitle: String { L("schedule.addBreakTitle") }
        static var timeUnavailableAlertTitle: String { L("schedule.timeUnavailableAlertTitle") }
        static var closeDayConfirmTitle: String { L("schedule.closeDayConfirmTitle") }
        static var closeDayButton: String { L("schedule.closeDayButton") }
        static func closeDayMessage(date: String) -> String {
            String(format: L("schedule.closeDayMessage"), date)
        }
        static var dayClosedNotice: String { L("schedule.dayClosedNotice") }
        static var dayOffNotice: String { L("schedule.dayOffNotice") }
        static var openWorkSchedule: String { L("schedule.openWorkSchedule") }
        static var reopenDayButton: String { L("schedule.reopenDayButton") }
    }

    enum Clients {
        static var noResults: String { L("clients.noResults") }
        static var noResultsHint: String { L("clients.noResultsHint") }
        static var clearFilters: String { L("clients.clearFilters") }
        static var title: String { L("clients.title") }
        static func subtitle(count: Int, newCount: Int) -> String {
            String(format: L("clients.subtitle"), count, newCount)
        }
        static var searchPlaceholder: String { L("clients.searchPlaceholder") }
        static var filterAll: String { L("clients.filterAll") }
        static var visits: String { L("clients.visits") }

        static var totalSpent: String { L("clients.totalSpent") }
        static var averageCheck: String { L("clients.averageCheck") }

        static var book: String { L("clients.book") }
        static var call: String { L("clients.call") }
        static var whatsApp: String { L("clients.whatsApp") }

        static var upcomingVisit: String { L("clients.upcomingVisit") }
        static var note: String { L("clients.note") }
        static var visitHistory: String { L("clients.visitHistory") }

        static var backToClients: String { L("clients.backToClients") }
        static var edit: String { L("clients.edit") }

        static var contactUnavailableTitle: String { L("clients.contactUnavailableTitle") }
        static var contactUnavailableMessage: String { L("clients.contactUnavailableMessage") }
    }

    enum AddClient {
        static var title: String { L("addClient.title") }
        static var subtitle: String { L("addClient.subtitle") }
        static var name: String { L("addClient.name") }
        static var namePlaceholder: String { L("addClient.namePlaceholder") }
        static var phone: String { L("addClient.phone") }
        static var phonePlaceholder: String { L("addClient.phonePlaceholder") }
        static var note: String { L("addClient.note") }
        static var notePlaceholder: String { L("addClient.notePlaceholder") }
        static var nameRequired: String { L("addClient.nameRequired") }
        static var phoneRequired: String { L("addClient.phoneRequired") }
        static func duplicatePhone(_ name: String) -> String { String(format: L("addClient.duplicatePhone"), name) }
        static var noVisits: String { L("addClient.noVisits") }
        static var cancel: String { L("addClient.cancel") }
        static var done: String { L("addClient.done") }
        static var save: String { L("addClient.save") }
        static var discardTitle: String { L("addClient.discardTitle") }
        static var discard: String { L("addClient.discard") }
        static var keepEditing: String { L("addClient.keepEditing") }
        static var saveError: String { L("addClient.saveError") }
        static var checkDetails: String { L("addClient.checkDetails") }
    }

    enum NewAppointment {
        static var title: String { L("newAppointment.title") }
        static var cancel: String { L("newAppointment.cancel") }

        static var client: String { L("newAppointment.client") }
        static var clientPlaceholder: String { L("newAppointment.clientPlaceholder") }
        static var service: String { L("newAppointment.service") }
        static var servicePlaceholder: String { L("newAppointment.servicePlaceholder") }
        static var noServicesHint: String { L("newAppointment.noServicesHint") }

        static var date: String { L("newAppointment.date") }
        static var calendarCell: String { L("newAppointment.calendarCell") }
        static var time: String { L("newAppointment.time") }
        static func slotsFree(_ free: Int, of total: Int) -> String {
            String(format: L("newAppointment.slotsFree"), free, total)
        }

        static var remindClient: String { L("newAppointment.remindClient") }

        static var total: String { L("newAppointment.total") }
        static var create: String { L("newAppointment.create") }

        static var clientSheetTitle: String { L("newAppointment.clientSheetTitle") }
        static var serviceSheetTitle: String { L("newAppointment.serviceSheetTitle") }
        static var datePickerTitle: String { L("newAppointment.datePickerTitle") }
        static var done: String { L("newAppointment.done") }

        static var discardTitle: String { L("newAppointment.discardTitle") }
        static var discardChanges: String { L("newAppointment.discardChanges") }
        static var keepEditing: String { L("newAppointment.keepEditing") }
        static var errorAlertTitle: String { L("newAppointment.errorAlertTitle") }
        static var ok: String { L("newAppointment.ok") }

        static var validationChooseClient: String { L("newAppointment.validationChooseClient") }
        static var validationChooseService: String { L("newAppointment.validationChooseService") }
        static var validationCheckPriceAndDuration: String { L("newAppointment.validationCheckPriceAndDuration") }
        static var validationChooseTime: String { L("newAppointment.validationChooseTime") }
        static func validationTimeUnavailable(date: String) -> String {
            String(format: L("newAppointment.validationTimeUnavailable"), date)
        }

        static var servicesSectionLabel: String { L("newAppointment.servicesSectionLabel") }
        static var adjustPriceAndDuration: String { L("newAppointment.adjustPriceAndDuration") }
        static var priceFieldLabel: String { L("newAppointment.priceFieldLabel") }
        static var pricePlaceholder: String { L("newAppointment.pricePlaceholder") }
        static func removeService(name: String) -> String { String(format: L("newAppointment.removeService"), name) }

        static var chooseServicesHint: String { L("newAppointment.chooseServicesHint") }
        static var noAvailableTimesTitle: String { L("newAppointment.noAvailableTimesTitle") }
        static var findNextAvailableDay: String { L("newAppointment.findNextAvailableDay") }
        static var findNextAvailableDayNoResult: String { L("newAppointment.findNextAvailableDayNoResult") }

        static var additionalInfoLabel: String { L("newAppointment.additionalInfoLabel") }
        static var notePlaceholder: String { L("newAppointment.notePlaceholder") }
        static var moreOptions: String { L("newAppointment.moreOptions") }

        static var newClientDisclosure: String { L("newAppointment.newClientDisclosure") }
        static var newClientNamePlaceholder: String { L("newAppointment.newClientNamePlaceholder") }
        static var newClientPhonePlaceholder: String { L("newAppointment.newClientPhonePlaceholder") }
        static func useDuplicateClient(name: String) -> String { String(format: L("newAppointment.useDuplicateClient"), name) }
        static var chooseNewClientButton: String { L("newAppointment.chooseNewClientButton") }
        static var noClientsFoundHint: String { L("newAppointment.noClientsFoundHint") }
        static var recentlyBookedSection: String { L("newAppointment.recentlyBookedSection") }
        static var searchPrompt: String { L("newAppointment.searchPrompt") }
        static var chooseClientTitle: String { L("newAppointment.chooseClientTitle") }
        static var chooseServicesTitle: String { L("newAppointment.chooseServicesTitle") }

        static var timeUnavailableMessage: String { L("newAppointment.timeUnavailableMessage") }

        static var periodMorning: String { L("newAppointment.periodMorning") }
        static var periodAfternoon: String { L("newAppointment.periodAfternoon") }
        static var periodEvening: String { L("newAppointment.periodEvening") }

        static var chooseServicesLabel: String { L("newAppointment.chooseServicesLabel") }
        static var addServiceLabel: String { L("newAppointment.addServiceLabel") }
        static var viewInSchedule: String { L("newAppointment.viewInSchedule") }
        static func appointmentsCreated(_ count: Int) -> String {
            count == 1 ? L("newAppointment.appointmentCreatedOne") : String(format: L("newAppointment.appointmentCreatedOther"), count)
        }
    }

    enum Notifications {
        static var title: String { L("notifications.title") }
        static var markAllRead: String { L("notifications.markAllRead") }
        static var filterAll: String { L("notifications.filterAll") }
        static var filterRequests: String { L("notifications.filterRequests") }
        static var filterCancellations: String { L("notifications.filterCancellations") }
        static var today: String { L("notifications.today") }
        static var yesterday: String { L("notifications.yesterday") }
        static var confirm: String { L("notifications.confirm") }
        static var decline: String { L("notifications.decline") }
        static var emptyTitle: String { L("notifications.emptyTitle") }
        static var emptySubtitle: String { L("notifications.emptySubtitle") }
        static var accessibilityRead: String { L("notifications.accessibilityRead") }
        static var accessibilityUnread: String { L("notifications.accessibilityUnread") }
    }

    enum Reminders {
        static var leadTitle: String { L("reminderLead.title") }
        static var leadHint: String { L("reminderLead.hint") }
        static var bookingLeadTitle: String { L("reminderLead.bookingTitle") }
    }

    enum ClientContact {
        static var toggle: String { L("clientContact.toggle") }
        static var hint: String { L("clientContact.hint") }
        static var phoneLabel: String { L("clientContact.phoneLabel") }
        static var phoneHint: String { L("clientContact.phoneHint") }
        static var savePhone: String { L("clientContact.savePhone") }
        static var saved: String { L("clientContact.saved") }
    }

    enum More {
        static var title: String { L("more.title") }
        static var profile: String { L("more.profile") }

        static var profileRole: String { L("more.profileRole") }
        static var profileNamePlaceholder: String { L("more.profileNamePlaceholder") }

        static var linkLabel: String { L("more.linkLabel") }
        static var copy: String { L("more.copy") }
        static var copied: String { L("more.copied") }
        static var showQR: String { L("more.showQR") }
        static var share: String { L("more.share") }
        /// The invitation sent with the booking link from More: the text, then the link on the next line.
        static func shareMessage(_ url: URL) -> String { L("more.shareMessage") + "\n" + url.absoluteString }
        static var qrSheetTitle: String { L("more.qrSheetTitle") }

        static var myServices: String { L("more.myServices") }
        static var workplace: String { L("more.workplace") }
        static var workSchedule: String { L("more.workSchedule") }
        static var notifications: String { L("more.notifications") }
        static var bookingSettings: String { L("more.bookingSettings") }
        static var bookingPage: String { L("more.bookingPage") }

        static var language: String { L("more.language") }
        /// The active language's own name (an autonym, e.g. "Русский" for
        /// Russian even when read from an English-language device) --
        /// these three names aren't translated prose, so they're fixed
        /// here rather than routed through the catalog. Reflects
        /// `LocalizationManager.shared.currentLanguage`: an explicit
        /// override if the user picked one in More > Language, otherwise
        /// whichever of our 3 supported languages the device's own
        /// Language & Region setting resolved to.
        static var languageValue: String {
            switch LocalizationManager.shared.currentLanguage {
            case .en: return "English"
            case .ru: return "Русский"
            case .kk: return "Қазақша"
            case .system:
                switch Bundle.main.preferredLocalizations.first {
                case "ru": return "Русский"
                case "kk": return "Қазақша"
                default: return "English"
                }
            }
        }
        static var languageHint: String { L("more.languageHint") }

        static var helpAndSupport: String { L("more.helpAndSupport") }
        static var about: String { L("more.about") }
        static var appTour: String { L("more.appTour") }

        static var logOut: String { L("more.logOut") }
        static var notSet: String { L("more.notSet") }

        static var logOutConfirmTitle: String { L("more.logOutConfirmTitle") }
        static var hoursValidationHint: String { L("more.hoursValidationHint") }
        static var saveChanges: String { L("more.saveChanges") }
        static var profileSectionLabel: String { L("more.profileSectionLabel") }
        static var notifyBookingRequestsToggle: String { L("more.notifyBookingRequestsToggle") }
        static var notifyConfirmationsToggle: String { L("more.notifyConfirmationsToggle") }
        static var notificationsHint: String { L("more.notificationsHint") }
        static var bookingPagePreviewTitle: String { L("more.bookingPagePreviewTitle") }
        static var bookingPagePreviewNote: String { L("more.bookingPagePreviewNote") }
    }

    enum Paywall {
        static var leadNew: String { L("paywall.leadNew") }
        static var leadBack: String { L("paywall.leadBack") }
        static var trialBadge: String { L("paywall.trialBadge") }
        static var year: String { L("paywall.year") }
        static var month: String { L("paywall.month") }
        static func save(_ percent: Int) -> String { String(format: L("paywall.save"), percent) }
        /// Markdown: the old price is struck through.
        static func instead(_ price: String) -> String { String(format: L("paywall.instead"), price) }
        static func perMonth(_ price: String) -> String { String(format: L("paywall.perMonth"), price) }
        static func perYear(_ price: String) -> String { String(format: L("paywall.perYear"), price) }
        static var monthly: String { L("paywall.monthly") }
        static func termsTrial(from date: String, price: String) -> String { String(format: L("paywall.termsTrial"), date, price) }
        static func termsPaid(_ price: String) -> String { String(format: L("paywall.termsPaid"), price) }
        static var ctaTrial: String { L("paywall.ctaTrial") }
        static var ctaBuy: String { L("paywall.ctaBuy") }
        static var ctaBuying: String { L("paywall.ctaBuying") }
        static var ctaLoading: String { L("paywall.ctaLoading") }
        static var ctaFailed: String { L("paywall.ctaFailed") }
        static var loadFailed: String { L("paywall.loadFailed") }
        static var loadFailedHint: String { L("paywall.loadFailedHint") }
        static var retry: String { L("paywall.retry") }
        static var cancelAnytime: String { L("paywall.cancelAnytime") }
        static var restore: String { L("paywall.restore") }
        static var restoring: String { L("paywall.restoring") }
        static var legal: String { L("paywall.legal") }
        static var close: String { L("paywall.close") }
        static var successPillPaid: String { L("paywall.successPillPaid") }
        static var successTitleTrial: String { L("paywall.successTitleTrial") }
        static var successTitlePaid: String { L("paywall.successTitlePaid") }
        static func successTextTrial(_ date: String) -> String { String(format: L("paywall.successTextTrial"), date) }
        static var successTextPaid: String { L("paywall.successTextPaid") }
        static var successToday: String { L("paywall.successToday") }
        static var successFree: String { L("paywall.successFree") }
        static var successThen: String { L("paywall.successThen") }
        static var successPaid: String { L("paywall.successPaid") }
        static var successNotePaid: String { L("paywall.successNotePaid") }
        static var successDone: String { L("paywall.successDone") }
        static var successOpenReport: String { L("paywall.successOpenReport") }
        static var successShowSubscription: String { L("paywall.successShowSubscription") }
        static var restored: String { L("paywall.restored") }
        static var nothingToRestore: String { L("paywall.nothingToRestore") }
        static var pending: String { L("paywall.pending") }
        static var failed: String { L("paywall.failed") }
    }

    enum Subscription {
        static var title: String { L("subscription.title") }
        static var moreFree: String { L("subscription.moreFree") }
        static func moreTrial(_ date: String) -> String { String(format: L("subscription.moreTrial"), date) }
        static func morePremium(_ date: String) -> String { String(format: L("subscription.morePremium"), date) }
        static var moreExpired: String { L("subscription.moreExpired") }
        static var moreFailed: String { L("subscription.moreFailed") }
        static var pillFree: String { L("subscription.pillFree") }
        static var pillTrial: String { L("subscription.pillTrial") }
        static var pillActive: String { L("subscription.pillActive") }
        static var pillCanceled: String { L("subscription.pillCanceled") }
        static var pillExpired: String { L("subscription.pillExpired") }
        static var heroFree: String { L("subscription.heroFree") }
        static func heroTrial(_ date: String) -> String { String(format: L("subscription.heroTrial"), date) }
        static func heroActive(_ date: String) -> String { String(format: L("subscription.heroActive"), date) }
        static func heroCanceled(_ date: String) -> String { String(format: L("subscription.heroCanceled"), date) }
        static func heroExpired(_ date: String) -> String { String(format: L("subscription.heroExpired"), date) }
        static var rowPlan: String { L("subscription.rowPlan") }
        static var rowStatus: String { L("subscription.rowStatus") }
        static var rowStarted: String { L("subscription.rowStarted") }
        static var rowStore: String { L("subscription.rowStore") }
        static var rowFirstCharge: String { L("subscription.rowFirstCharge") }
        static var rowNextCharge: String { L("subscription.rowNextCharge") }
        static var rowAccessUntil: String { L("subscription.rowAccessUntil") }
        static var rowEnded: String { L("subscription.rowEnded") }
        static var rowAutoRenew: String { L("subscription.rowAutoRenew") }
        static var planYear: String { L("subscription.planYear") }
        static var planMonth: String { L("subscription.planMonth") }
        static var statusTrial: String { L("subscription.statusTrial") }
        static var statusActive: String { L("subscription.statusActive") }
        static var statusCanceled: String { L("subscription.statusCanceled") }
        static var statusExpired: String { L("subscription.statusExpired") }
        static var autoRenewOn: String { L("subscription.autoRenewOn") }
        static var autoRenewOff: String { L("subscription.autoRenewOff") }
        static var storeApple: String { L("subscription.storeApple") }
        static func noteTrial(_ date: String) -> String { String(format: L("subscription.noteTrial"), date) }
        static func noteCanceled(_ date: String) -> String { String(format: L("subscription.noteCanceled"), date) }
        static var noteExpired: String { L("subscription.noteExpired") }
        static var noteOtherStore: String { L("subscription.noteOtherStore") }
        static var resume: String { L("subscription.resume") }
        static var manage: String { L("subscription.manage") }
        static func toYear(_ percent: Int) -> String { String(format: L("subscription.toYear"), percent) }
        static var toMonth: String { L("subscription.toMonth") }
        static var featuresIncluded: String { L("subscription.featuresIncluded") }
        static var featuresLocked: String { L("subscription.featuresLocked") }
        static var loadFailed: String { L("subscription.loadFailed") }
        static var loadFailedHint: String { L("subscription.loadFailedHint") }
        static var remindersTitle: String { L("subscription.remindersTitle") }
        static func remindersUsed(_ used: Int, of limit: Int) -> String { String(format: L("subscription.remindersUsed"), used, limit) }
        static var remindersFull: String { L("subscription.remindersFull") }
        static var premiumBadge: String { L("premium.badge") }
    }

    enum Report {
        static var title: String { L("report.title") }
        static var new: String { L("report.new") }
        static var heroProfit: String { L("report.heroProfit") }
        static var heroIncome: String { L("report.heroIncome") }
        static var profitNoVisits: String { L("report.profitNoVisits") }
        static var profitCurrent: String { L("report.profitCurrent") }
        static var profitPast: String { L("report.profitPast") }
        static var income: String { L("report.income") }
        static var expenses: String { L("report.expenses") }
        static var openExpenses: String { L("report.openExpenses") }
        static var addExpenses: String { L("report.addExpenses") }
        static var addExpensesHint: String { L("report.addExpensesHint") }
        static var footnote: String { L("report.footnote") }
        static var chartTitle: String { L("report.chartTitle") }
        static var noVisitsTitle: String { L("report.noVisitsTitle") }
        static var noVisitsHint: String { L("report.noVisitsHint") }
        static var visits: String { L("report.visits") }
        static var done: String { L("report.done") }
        static var average: String { L("report.average") }
        static var cancelled: String { L("report.cancelled") }
        static var noShow: String { L("report.noShow") }
        static var loss: String { L("report.loss") }
        static var load: String { L("report.load") }
        static var loadHint: String { L("report.loadHint") }
        static var busiest: String { L("report.busiest") }
        static var clients: String { L("report.clients") }
        static var clientsNew: String { L("report.clientsNew") }
        static var clientsReturning: String { L("report.clientsReturning") }
        static var lapsed: String { L("report.lapsed") }
        static var lapsedHint: String { L("report.lapsedHint") }
        static var top: String { L("report.top") }
        static var beforeDiscounts: String { L("report.beforeDiscounts") }
        static var errorTitle: String { L("report.errorTitle") }
        static var emptyTitle: String { L("report.emptyTitle") }
        static var emptyPast: String { L("report.emptyPast") }
        static var emptyCurrent: String { L("report.emptyCurrent") }
        static func partial(month: String, day: String) -> String { String(format: L("report.partial"), month, day) }
        static func chartSum(_ total: String) -> String { String(format: L("report.chartSum"), total) }
        static func thousands(_ value: String) -> String { String(format: L("report.thousands"), value) }
        static func millions(_ value: String) -> String { String(format: L("report.millions"), value) }
        static var lockedTitle: String { L("report.lockedTitle") }
        static var lockedText: String { L("report.lockedText") }
        static func clientsMonth(_ value: Int) -> String { String(format: L("report.clientsMonth"), String(format: L("plural.client" + Plural.form(value)), value)) }
        /// "vs October", from the month number "10".
        static func versus(month: String) -> String { L("report.vs." + month) }
    }

    enum Expenses {
        static var title: String { L("expenses.title") }
        static var spentMonth: String { L("expenses.spentMonth") }
        static var today: String { L("expenses.today") }
        static var yesterday: String { L("expenses.yesterday") }
        static var monthly: String { L("expenses.monthly") }
        static var stoppedTag: String { L("expenses.stoppedTag") }
        static var add: String { L("expenses.add") }
        static var emptyTitle: String { L("expenses.emptyTitle") }
        static var emptyHint: String { L("expenses.emptyHint") }
        static var errorTitle: String { L("expenses.errorTitle") }
        static var errorHint: String { L("expenses.errorHint") }
        static var retry: String { L("expenses.retry") }
        static var previousMonth: String { L("expenses.previousMonth") }
        static var nextMonth: String { L("expenses.nextMonth") }
        static var new: String { L("expenses.new") }
        static var edit: String { L("expenses.edit") }
        static var close: String { L("expenses.close") }
        static var amount: String { L("expenses.amount") }
        static var tooMuch: String { L("expenses.tooMuch") }
        static var zero: String { L("expenses.zero") }
        static var category: String { L("expenses.category") }
        static var date: String { L("expenses.date") }
        static func todayDate(day: String) -> String { String(format: L("expenses.todayDate"), day) }
        static func yesterdayDate(day: String) -> String { String(format: L("expenses.yesterdayDate"), day) }
        static func dateMonthly(day: String) -> String { String(format: L("expenses.dateMonthly"), day) }
        static var note: String { L("expenses.note") }
        static var notePlaceholder: String { L("expenses.notePlaceholder") }
        static var `repeat`: String { L("expenses.repeat") }
        static var repeatHint: String { L("expenses.repeatHint") }
        static func nextTime(day: String) -> String { String(format: L("expenses.nextTime"), day) }
        static var resumeHint: String { L("expenses.resumeHint") }
        static var allMonths: String { L("expenses.allMonths") }
        static func stoppedSince(day: String) -> String { String(format: L("expenses.stoppedSince"), day) }
        static var save: String { L("expenses.save") }
        static var saving: String { L("expenses.saving") }
        static var stop: String { L("expenses.stop") }
        static var stopTitle: String { L("expenses.stopTitle") }
        static func stopBody(name: String) -> String { String(format: L("expenses.stopBody"), name) }
        static var stopConfirm: String { L("expenses.stopConfirm") }
        static var delete: String { L("expenses.delete") }
        static var deleteExpense: String { L("expenses.deleteExpense") }
        static var deleteTitle: String { L("expenses.deleteTitle") }
        static var deleteAllTitle: String { L("expenses.deleteAllTitle") }
        static func deleteAllBody(name: String) -> String { String(format: L("expenses.deleteAllBody"), name) }
        static var deleteAll: String { L("expenses.deleteAll") }
        static var cancel: String { L("expenses.cancel") }
        static var pickDate: String { L("expenses.pickDate") }
        static var done: String { L("expenses.done") }
        static func count(_ value: Int) -> String { String(format: L("plural.expense" + Plural.form(value)), value) }
        static func added(amount: String) -> String { String(format: L("banner.expenseAdded"), amount) }
        static var bannerSaved: String { L("banner.expenseSaved") }
        static var bannerDeleted: String { L("banner.expenseDeleted") }
        static var bannerStopped: String { L("banner.expenseStopped") }
        static func categoryName(_ code: String) -> String { L("expenses.category." + code) }
    }

    enum TabBar {
        static var home: String { L("tabBar.home") }
        static var schedule: String { L("tabBar.schedule") }
        static var clients: String { L("tabBar.clients") }
        static var notifications: String { L("tabBar.notifications") }
        static var more: String { L("tabBar.more") }
    }

    /// Small pieces of copy reused verbatim across more than one screen
    /// (e.g. both Schedule's break picker and New Appointment show a
    /// plain "N min" label) -- one catalog key instead of duplicating the
    /// same translation under multiple namespaces.
    enum Common {
        static var ok: String { L("common.ok") }
        static func minutesShort(_ count: Int) -> String { String(format: L("common.minutesShort"), count) }
        /// Compact visit length as in the design: "45 мин", "1 ч", "1 ч 30".
        static func duration(_ minutes: Int) -> String {
            guard minutes >= 60 else { return minutesShort(minutes) }
            let hours = String(format: L("common.durationHours"), minutes / 60)
            return minutes % 60 == 0 ? hours : "\(hours) \(minutes % 60)"
        }
    }
}

extension Strings {
    enum AppUpdate {
        static var requiredTitle: String { L("appUpdate.requiredTitle") }
        static var requiredMessage: String { L("appUpdate.requiredMessage") }
        static var optionalTitle: String { L("appUpdate.optionalTitle") }
        static var optionalMessage: String { L("appUpdate.optionalMessage") }
        static var update: String { L("appUpdate.update") }
        static var skip: String { L("appUpdate.skip") }
        static var storeOpenFailed: String { L("appUpdate.storeOpenFailed") }
    }
}
