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
    enum CalendarPicker {
        static let title = L("calendarPicker.title")
        static let today = L("calendarPicker.today")
        static let cancel = L("calendarPicker.cancel")
        static let confirm = L("calendarPicker.confirm")
        static let previousMonth = L("calendarPicker.previousMonth")
        static let nextMonth = L("calendarPicker.nextMonth")
    }

    enum Auth {
        static let appBadge = L("auth.appBadge")

        static let phoneTitle = L("auth.phoneTitle")
        static let phoneSubtitle = L("auth.phoneSubtitle")
        static let phoneCountryCode = L("auth.phoneCountryCode")
        static let phonePlaceholder = L("auth.phonePlaceholder")

        static let feature1Title = L("auth.feature1Title")
        static let feature1Subtitle = L("auth.feature1Subtitle")
        static let feature2Title = L("auth.feature2Title")
        static let feature2Subtitle = L("auth.feature2Subtitle")
        static let feature3Title = L("auth.feature3Title")
        static let feature3Subtitle = L("auth.feature3Subtitle")

        static let termsNotice = L("auth.termsNotice")
        static let getCode = L("auth.getCode")

        static let back = L("auth.back")
        static let codeTitle = L("auth.codeTitle")
        static func codeSubtitle(phone: String) -> String { String(format: L("auth.codeSubtitle"), phone) }
        static func resendIn(seconds: Int) -> String {
            let clock = "0:" + String(format: "%02d", seconds)
            return String(format: L("auth.resendIn"), clock)
        }
        static let resendNow = L("auth.resendNow")
        static let confirm = L("auth.confirm")
    }

    enum Registration {
        static let back = L("registration.back")
        static let next = L("registration.next")
        static let done = L("registration.done")
        static let cancel = L("registration.cancel")
        static let add = L("registration.add")

        // About you
        static let aboutYouTitle = L("registration.aboutYouTitle")
        static let photoTitle = L("registration.photoTitle")
        static let photoSubtitle = L("registration.photoSubtitle")
        static let photoUpload = L("registration.photoUpload")
        static let photoChange = L("registration.photoChange")
        static let firstName = L("registration.firstName")
        static let firstNamePlaceholder = L("registration.firstNamePlaceholder")
        static let lastName = L("registration.lastName")
        static let lastNamePlaceholder = L("registration.lastNamePlaceholder")
        static let dateOfBirth = L("registration.dateOfBirth")
        static let email = L("registration.email")
        static let emailPlaceholder = L("registration.emailPlaceholder")

        // My work
        static let myWorkTitle = L("registration.myWorkTitle")
        static let myWorkSubtitle = L("registration.myWorkSubtitle")
        static let specialization = L("registration.specialization")
        static let specializationPlaceholder = L("registration.specializationPlaceholder")
        static let yearsOfExperience = L("registration.yearsOfExperience")
        static let portfolioTitle = L("registration.portfolioTitle")
        static let portfolioAdd = L("registration.portfolioAdd")
        static let portfolioHint = L("registration.portfolioHint")

        static let specializationSheetTitle = L("registration.specializationSheetTitle")
        static let specializationSheetSubtitle = L("registration.specializationSheetSubtitle")
        static let addCustomOption = L("registration.addCustomOption")
        static let customSpecializationTitle = L("registration.customSpecializationTitle")
        static let customSpecializationPlaceholder = L("registration.customSpecializationPlaceholder")

        // Workplace
        static let workplaceTitle = L("registration.workplaceTitle")
        static let workplaceSubtitle = L("registration.workplaceSubtitle")
        static let city = L("registration.city")
        static let cityPlaceholder = L("registration.cityPlaceholder")
        static let region = L("registration.region")
        static let regionPlaceholder = L("registration.regionPlaceholder")
        static let address = L("registration.address")
        static let addressPlaceholder = L("registration.addressPlaceholder")
        static let apartment = L("registration.apartment")
        static let apartmentPlaceholder = L("registration.apartmentPlaceholder")
        static let floor = L("registration.floor")
        static let entrance = L("registration.entrance")
        static let dashPlaceholder = L("registration.dashPlaceholder")
        static let additionalInfo = L("registration.additionalInfo")
        static let additionalInfoPlaceholder = L("registration.additionalInfoPlaceholder")

        // My services
        static let myServicesTitle = L("registration.myServicesTitle")
        static let myServicesSubtitle = L("registration.myServicesSubtitle")
        static let noServicesTitle = L("registration.noServicesTitle")
        static let noServicesSubtitle = L("registration.noServicesSubtitle")
        static let addService = L("registration.addService")

        // Add service
        static let addServiceTitle = L("registration.addServiceTitle")
        static let service = L("registration.service")
        static let servicePlaceholder = L("registration.servicePlaceholder")
        static let duration = L("registration.duration")
        static let price = L("registration.price")
        static let currency = L("registration.currency")
        static let saveService = L("registration.saveService")

        static let serviceSheetTitle = L("registration.serviceSheetTitle")
        static func serviceSheetSubtitle(specialization: String) -> String {
            String(format: L("registration.serviceSheetSubtitle"), specialization)
        }
        static let serviceSheetSubtitleNoSpec = L("registration.serviceSheetSubtitleNoSpec")
        static let customServiceTitle = L("registration.customServiceTitle")
        static let customServicePlaceholder = L("registration.customServicePlaceholder")
        static let customDuration = L("registration.customDuration")
        static let customDurationTitle = L("registration.customDurationTitle")
        static let hours = L("registration.hours")
        static let minutes = L("registration.minutes")

        // Working hours
        static let workingHoursTitle = L("registration.workingHoursTitle")
        static let workingHoursSubtitle = L("registration.workingHoursSubtitle")
        static let workingHours = L("registration.workingHours")
        static let breakTime = L("registration.breakTime")
        static let timeFrom = L("registration.timeFrom")
        static let timeTo = L("registration.timeTo")
        static let promoTitle = L("registration.promoTitle")
        static let promoSubtitle = L("registration.promoSubtitle")
    }

    enum Media {
        static let chooseSource = L("media.chooseSource")
        static let takePhoto = L("media.takePhoto")
        static let chooseFromLibrary = L("media.chooseFromLibrary")
        static let cancel = L("media.cancel")
    }

    enum Home {
        static let greeting = L("home.greeting")
        static let clientsStat = L("home.clientsStat")
        static let untilVisitStat = L("home.untilVisitStat")
        static let minutes = L("home.minutes")

        static let newRequest = L("home.newRequest")
        static let confirm = L("home.confirm")
        static let decline = L("home.decline")

        static let todayAppointments = L("home.todayAppointments")
        static let all = L("home.all")
        static func moreToday(count: Int, time: String) -> String {
            String(format: L("home.moreToday"), count, time)
        }

        static let emptyTitle = L("home.emptyTitle")
        static let emptySubtitle = L("home.emptySubtitle")
        static let shareLink = L("home.shareLink")
        static let showQRCode = L("home.showQRCode")

        static let addClient = L("home.addClient")
    }

    enum Appointment {
        static let additionalInfo = L("appointment.additionalInfo")
        static let more = L("appointment.more")
    }

    enum Schedule {
        static let title = L("schedule.title")
        static let week = L("schedule.week")
        static let month = L("schedule.month")
        static let breakLabel = L("schedule.breakLabel")

        static let noAppointmentsTitle = L("schedule.noAppointmentsTitle")
        static let noAppointmentsSubtitle = L("schedule.noAppointmentsSubtitle")

        static func appointmentsCount(_ count: Int) -> String {
            count == 1 ? L("schedule.appointmentsCountOne") : String(format: L("schedule.appointmentsCountOther"), count)
        }

        static let addAppointment = L("schedule.addAppointment")
        static let addBreak = L("schedule.addBreak")
        static let cancelDay = L("schedule.cancelDay")

        static let durationPickerLabel = L("schedule.durationPickerLabel")
        static let startPickerLabel = L("schedule.startPickerLabel")
        static let noFreeTimeForBreak = L("schedule.noFreeTimeForBreak")
        static let addBreakTitle = L("schedule.addBreakTitle")
        static let timeUnavailableAlertTitle = L("schedule.timeUnavailableAlertTitle")
        static let closeDayConfirmTitle = L("schedule.closeDayConfirmTitle")
        static let closeDayButton = L("schedule.closeDayButton")
        static func closeDayMessage(date: String) -> String {
            String(format: L("schedule.closeDayMessage"), date)
        }
        static let dayClosedNotice = L("schedule.dayClosedNotice")
        static let reopenDayButton = L("schedule.reopenDayButton")
    }

    enum Clients {
        static let noResults = L("clients.noResults")
        static let noResultsHint = L("clients.noResultsHint")
        static let clearFilters = L("clients.clearFilters")
        static let title = L("clients.title")
        static func subtitle(count: Int, newCount: Int) -> String {
            String(format: L("clients.subtitle"), count, newCount)
        }
        static let searchPlaceholder = L("clients.searchPlaceholder")
        static let filterAll = L("clients.filterAll")
        static let visits = L("clients.visits")

        static let totalSpent = L("clients.totalSpent")
        static let averageCheck = L("clients.averageCheck")

        static let book = L("clients.book")
        static let call = L("clients.call")
        static let whatsApp = L("clients.whatsApp")

        static let upcomingVisit = L("clients.upcomingVisit")
        static let note = L("clients.note")
        static let visitHistory = L("clients.visitHistory")

        static let backToClients = L("clients.backToClients")
        static let edit = L("clients.edit")

        static let contactUnavailableTitle = L("clients.contactUnavailableTitle")
        static let contactUnavailableMessage = L("clients.contactUnavailableMessage")
    }

    enum AddClient {
        static let title = L("addClient.title")
        static let subtitle = L("addClient.subtitle")
        static let name = L("addClient.name")
        static let namePlaceholder = L("addClient.namePlaceholder")
        static let phone = L("addClient.phone")
        static let phonePlaceholder = L("addClient.phonePlaceholder")
        static let note = L("addClient.note")
        static let notePlaceholder = L("addClient.notePlaceholder")
        static let nameRequired = L("addClient.nameRequired")
        static let phoneRequired = L("addClient.phoneRequired")
        static func duplicatePhone(_ name: String) -> String { String(format: L("addClient.duplicatePhone"), name) }
        static let noVisits = L("addClient.noVisits")
        static let cancel = L("addClient.cancel")
        static let done = L("addClient.done")
        static let save = L("addClient.save")
        static let discardTitle = L("addClient.discardTitle")
        static let discard = L("addClient.discard")
        static let keepEditing = L("addClient.keepEditing")
        static let saveError = L("addClient.saveError")
        static let checkDetails = L("addClient.checkDetails")
    }

    enum NewAppointment {
        static let title = L("newAppointment.title")
        static let cancel = L("newAppointment.cancel")

        static let client = L("newAppointment.client")
        static let clientPlaceholder = L("newAppointment.clientPlaceholder")
        static let service = L("newAppointment.service")
        static let servicePlaceholder = L("newAppointment.servicePlaceholder")
        static let noServicesHint = L("newAppointment.noServicesHint")

        static let date = L("newAppointment.date")
        static let calendarCell = L("newAppointment.calendarCell")
        static let time = L("newAppointment.time")
        static func slotsFree(_ free: Int, of total: Int) -> String {
            String(format: L("newAppointment.slotsFree"), free, total)
        }

        static let remindClient = L("newAppointment.remindClient")
        static let repeatWeekly = L("newAppointment.repeatWeekly")

        static let total = L("newAppointment.total")
        static let create = L("newAppointment.create")

        static let clientSheetTitle = L("newAppointment.clientSheetTitle")
        static let serviceSheetTitle = L("newAppointment.serviceSheetTitle")
        static let datePickerTitle = L("newAppointment.datePickerTitle")
        static let done = L("newAppointment.done")

        static let discardTitle = L("newAppointment.discardTitle")
        static let discardChanges = L("newAppointment.discardChanges")
        static let keepEditing = L("newAppointment.keepEditing")
        static let errorAlertTitle = L("newAppointment.errorAlertTitle")
        static let ok = L("newAppointment.ok")

        static let validationChooseClient = L("newAppointment.validationChooseClient")
        static let validationChooseService = L("newAppointment.validationChooseService")
        static let validationCheckPriceAndDuration = L("newAppointment.validationCheckPriceAndDuration")
        static let validationChooseTime = L("newAppointment.validationChooseTime")
        static func validationTimeUnavailable(date: String) -> String {
            String(format: L("newAppointment.validationTimeUnavailable"), date)
        }

        static let servicesSectionLabel = L("newAppointment.servicesSectionLabel")
        static let adjustPriceAndDuration = L("newAppointment.adjustPriceAndDuration")
        static let priceFieldLabel = L("newAppointment.priceFieldLabel")
        static let pricePlaceholder = L("newAppointment.pricePlaceholder")
        static func removeService(name: String) -> String { String(format: L("newAppointment.removeService"), name) }

        static let chooseServicesHint = L("newAppointment.chooseServicesHint")
        static let noAvailableTimesTitle = L("newAppointment.noAvailableTimesTitle")
        static let findNextAvailableDay = L("newAppointment.findNextAvailableDay")
        static let findNextAvailableDayNoResult = L("newAppointment.findNextAvailableDayNoResult")

        static let additionalInfoLabel = L("newAppointment.additionalInfoLabel")
        static let notePlaceholder = L("newAppointment.notePlaceholder")
        static let moreOptions = L("newAppointment.moreOptions")
        static let reminderPreviewNote = L("newAppointment.reminderPreviewNote")
        static func visitsInTotal(_ count: Int) -> String { String(format: L("newAppointment.visitsInTotal"), count) }
        static func lastVisitLabel(_ date: String) -> String { String(format: L("newAppointment.lastVisitLabel"), date) }
        static func perVisitCount(_ count: Int) -> String { String(format: L("newAppointment.perVisitCount"), count) }

        static let newClientDisclosure = L("newAppointment.newClientDisclosure")
        static let newClientNamePlaceholder = L("newAppointment.newClientNamePlaceholder")
        static let newClientPhonePlaceholder = L("newAppointment.newClientPhonePlaceholder")
        static func useDuplicateClient(name: String) -> String { String(format: L("newAppointment.useDuplicateClient"), name) }
        static let chooseNewClientButton = L("newAppointment.chooseNewClientButton")
        static let noClientsFoundHint = L("newAppointment.noClientsFoundHint")
        static let recentlyBookedSection = L("newAppointment.recentlyBookedSection")
        static let searchPrompt = L("newAppointment.searchPrompt")
        static let chooseClientTitle = L("newAppointment.chooseClientTitle")
        static let chooseServicesTitle = L("newAppointment.chooseServicesTitle")

        static let timeUnavailableMessage = L("newAppointment.timeUnavailableMessage")

        static let periodMorning = L("newAppointment.periodMorning")
        static let periodAfternoon = L("newAppointment.periodAfternoon")
        static let periodEvening = L("newAppointment.periodEvening")

        static let chooseServicesLabel = L("newAppointment.chooseServicesLabel")
        static let addServiceLabel = L("newAppointment.addServiceLabel")
        static let viewInSchedule = L("newAppointment.viewInSchedule")
        static func appointmentsCreated(_ count: Int) -> String {
            count == 1 ? L("newAppointment.appointmentCreatedOne") : String(format: L("newAppointment.appointmentCreatedOther"), count)
        }
    }

    enum Notifications {
        static let title = L("notifications.title")
        static let markAllRead = L("notifications.markAllRead")
        static let filterAll = L("notifications.filterAll")
        static let filterRequests = L("notifications.filterRequests")
        static let filterCancellations = L("notifications.filterCancellations")
        static let today = L("notifications.today")
        static let yesterday = L("notifications.yesterday")
        static let confirm = L("notifications.confirm")
        static let decline = L("notifications.decline")
        static let emptyTitle = L("notifications.emptyTitle")
        static let emptySubtitle = L("notifications.emptySubtitle")
        static let accessibilityRead = L("notifications.accessibilityRead")
        static let accessibilityUnread = L("notifications.accessibilityUnread")
    }

    enum More {
        static let title = L("more.title")
        static let profile = L("more.profile")

        static let profileRole = L("more.profileRole")
        static let profileNamePlaceholder = L("more.profileNamePlaceholder")

        static let linkLabel = L("more.linkLabel")
        static let copy = L("more.copy")
        static let copied = L("more.copied")
        static let showQR = L("more.showQR")
        static let share = L("more.share")
        static let qrSheetTitle = L("more.qrSheetTitle")

        static let myServices = L("more.myServices")
        static let workplace = L("more.workplace")
        static let workSchedule = L("more.workSchedule")
        static let notifications = L("more.notifications")
        static let bookingPage = L("more.bookingPage")

        static let language = L("more.language")
        /// The current app language's own name (an autonym, e.g. "Русский"
        /// for Russian even when read from an English-language device) --
        /// these three names aren't translated prose, so they're fixed
        /// here rather than routed through the catalog. Reflects
        /// `Bundle.main.preferredLocalizations`, i.e. whichever of our 3
        /// supported languages the system actually resolved for this
        /// launch (device Language & Region, or a per-app language
        /// override set in iOS Settings).
        static var languageValue: String {
            switch Bundle.main.preferredLocalizations.first {
            case "ru": return "Русский"
            case "kk": return "Қазақша"
            default: return "English"
            }
        }
        static let languageInfoMessage = L("more.languageInfoMessage")

        static let helpAndSupport = L("more.helpAndSupport")
        static let about = L("more.about")
        static let appVersion = L("more.appVersion")

        static let logOut = L("more.logOut")
        static let notSet = L("more.notSet")

        static let logOutConfirmTitle = L("more.logOutConfirmTitle")
        static let logOutConfirmMessage = L("more.logOutConfirmMessage")
        static let hoursValidationHint = L("more.hoursValidationHint")
        static let saveChanges = L("more.saveChanges")
        static let profileSectionLabel = L("more.profileSectionLabel")
        static let notifyBookingRequestsToggle = L("more.notifyBookingRequestsToggle")
        static let notificationsPreviewNote = L("more.notificationsPreviewNote")
        static let bookingPagePreviewTitle = L("more.bookingPagePreviewTitle")
        static let bookingPagePreviewNote = L("more.bookingPagePreviewNote")
        static let supportInfoTitle = L("more.supportInfoTitle")
        static let supportInfoMessage = L("more.supportInfoMessage")
        static func aboutTitle(version: String) -> String { String(format: L("more.aboutTitle"), version) }
        static let aboutInfoMessage = L("more.aboutInfoMessage")
    }

    enum TabBar {
        static let home = L("tabBar.home")
        static let schedule = L("tabBar.schedule")
        static let clients = L("tabBar.clients")
        static let notifications = L("tabBar.notifications")
        static let more = L("tabBar.more")
    }

    /// Small pieces of copy reused verbatim across more than one screen
    /// (e.g. both Schedule's break picker and New Appointment show a
    /// plain "N min" label) -- one catalog key instead of duplicating the
    /// same translation under multiple namespaces.
    enum Common {
        static func minutesShort(_ count: Int) -> String { String(format: L("common.minutesShort"), count) }
    }
}
