import Foundation

/// All user-facing copy lives here, grouped by screen/section, instead of
/// being inlined in views. English is the source language the mockup was
/// translated into; this indirection is what makes future localization a
/// find-and-replace instead of a hunt through SwiftUI views.
enum Strings {
    enum CalendarPicker {
        static let title = "Choose date"
        static let today = "Today"
        static let cancel = "Cancel"
        static let confirm = "Select date"
        static let previousMonth = "Previous month"
        static let nextMonth = "Next month"
    }

    enum Auth {
        static let appBadge = "MasterApp"

        static let phoneTitle = "Your phone\nnumber"
        static let phoneSubtitle = "We'll send a verification code by SMS"
        static let phoneCountryCode = "+7"
        static let phonePlaceholder = "(777) 123 - 45 - 67"

        static let feature1Title = "Schedule and appointments"
        static let feature1Subtitle = "All of the day's visits in one screen"
        static let feature2Title = "Clients book themselves"
        static let feature2Subtitle = "You send a link, the app holds the slots"
        static let feature3Title = "Reminders without you"
        static let feature3Subtitle = "The client gets an SMS before the visit"

        static let termsNotice = "By continuing, you agree to the Terms of Use"
        static let getCode = "Get code"

        static let back = "‹ Back"
        static let codeTitle = "SMS code"
        static func codeSubtitle(phone: String) -> String { "Sent to \(phone)" }
        static func resendIn(seconds: Int) -> String { "Resend in 0:\(String(format: "%02d", seconds))" }
        static let resendNow = "Resend code"
        static let confirm = "Confirm"
    }

    enum Registration {
        static let back = "‹ Back"
        static let next = "Next"
        static let done = "Done"

        // About you
        static let aboutYouTitle = "About you"
        static let photoTitle = "Profile photo"
        static let photoSubtitle = "Clients see it on the booking page"
        static let photoUpload = "Upload"
        static let photoChange = "Change photo"
        static let firstName = "First name"
        static let firstNamePlaceholder = "Not set"
        static let lastName = "Last name"
        static let lastNamePlaceholder = "Not set"
        static let dateOfBirth = "Date of birth"
        static let email = "Email for notifications"
        static let emailPlaceholder = "Not set"

        // My work
        static let myWorkTitle = "My work"
        static let myWorkSubtitle = "Clients see this on the booking page"
        static let specialization = "Specialization"
        static let specializationPlaceholder = "Choose a specialization"
        static let yearsOfExperience = "Years of experience"
        static let portfolioTitle = "Work samples & documents"
        static let portfolioAdd = "Add"
        static let portfolioHint = "Work photos, certificates and diplomas, or a photo of your workplace"

        static let specializationSheetTitle = "Specialization"
        static let specializationSheetSubtitle = "Pick one"
        static let addCustomOption = "Add your own"
        static let customSpecializationTitle = "Your own specialization"
        static let customSpecializationPlaceholder = "e.g. Nutritionist"
        static let add = "Add"

        // Workplace
        static let workplaceTitle = "Workplace"
        static let workplaceSubtitle = "The client sees the address in their booking confirmation"
        static let city = "City"
        static let cityPlaceholder = "e.g. Almaty"
        static let region = "Region"
        static let regionPlaceholder = "e.g. Almaty region"
        static let address = "Address"
        static let addressPlaceholder = "Street, building"
        static let apartment = "Apartment / office"
        static let apartmentPlaceholder = "Not set"
        static let floor = "Floor"
        static let entrance = "Entrance"
        static let dashPlaceholder = "—"
        static let additionalInfo = "Additional info"
        static let additionalInfoPlaceholder = "Intercom code, how to find the entrance, landmarks"

        // My services
        static let myServicesTitle = "My services"
        static let myServicesSubtitle = "Clients choose from this list when booking"
        static let noServicesTitle = "No services yet"
        static let noServicesSubtitle = "Add something clients can book"
        static let addService = "+ Add service"

        // Add service
        static let addServiceTitle = "New service"
        static let cancel = "Cancel"
        static let service = "Service"
        static let servicePlaceholder = "Choose a service"
        static let duration = "Duration"
        static let price = "Price"
        static let currency = "₸"
        static let saveService = "Add service"

        static let serviceSheetTitle = "Service"
        static func serviceSheetSubtitle(specialization: String) -> String { "Services for \"\(specialization)\"" }
        static let serviceSheetSubtitleNoSpec = "Choose a specialization on the \"My work\" step first"
        static let customServiceTitle = "Your own service"
        static let customServicePlaceholder = "Service name"
        static let customDuration = "+ Custom"
        static let customDurationTitle = "Custom duration"
        static let hours = "Hours"
        static let minutes = "Minutes"

        // Working hours
        static let workingHoursTitle = "Work schedule"
        static let workingHoursSubtitle = "Which days do you work?"
        static let workingHours = "Working hours"
        static let breakTime = "Break"
        static let timeFrom = "From"
        static let timeTo = "To"
        static let promoTitle = "First month free"
        static let promoSubtitle = "Then 500 ₸ (~$1) per month. Cancel anytime."
    }

    enum Media {
        static let chooseSource = "Add Photo"
        static let takePhoto = "Take Photo"
        static let chooseFromLibrary = "Choose from Library"
        static let cancel = "Cancel"
    }

    enum Home {
        static let greeting = "Hi"
        static let clientsStat = "Clients"
        static let untilVisitStat = "Until visit"
        static let minutes = "minutes"

        static let newRequest = "New request"
        static let confirm = "Confirm"
        static let decline = "Decline"

        static let todayAppointments = "Today's appointments"
        static let all = "All"
        static func moreToday(count: Int, time: String) -> String {
            "\(count) more at \(time)"
        }

        static let emptyTitle = "No appointments today"
        static let emptySubtitle = "Send clients your link or QR code -- they'll book themselves"
        static let shareLink = "Share link"
        static let showQRCode = "QR code"

        static let addClient = "+ Add client"
    }

    enum Appointment {
        static let additionalInfo = "Additional info"
        static let more = "More"
    }

    enum Schedule {
        static let title = "Schedule"
        static let week = "Week"
        static let month = "Month"
        static let breakLabel = "Break"

        static let noAppointmentsTitle = "No appointments"
        static let noAppointmentsSubtitle = "If it's a work day, clients will see it as open"

        static func appointmentsCount(_ count: Int) -> String {
            count == 1 ? "1 appointment" : "\(count) appointments"
        }

        static let addAppointment = "+ Appointment"
        static let addBreak = "Break"
        static let cancelDay = "Cancel all appointments · close the day"
    }

    enum Clients {
        static let noResults = "No clients found"
        static let noResultsHint = "Try another name, phone number, or filter."
        static let clearFilters = "Clear search and filters"
        static let title = "Clients"
        static func subtitle(count: Int, newCount: Int) -> String {
            "\(count) people · \(newCount) new this month"
        }
        static let searchPlaceholder = "Search by name or number"
        static let filterAll = "All"
        static let visits = "visits"

        static let totalSpent = "total"
        static let averageCheck = "average check"

        static let book = "Book"
        static let call = "Call"
        static let whatsApp = "WhatsApp"

        static let upcomingVisit = "Upcoming visit"
        static let note = "Note"
        static let visitHistory = "Visit history"

        static let backToClients = "‹ Clients"
        static let edit = "Edit"
    }

    enum AddClient {
        static let title = "New client"
        static let subtitle = "Add contact details now. You can book an appointment later."
        static let name = "Name"
        static let namePlaceholder = "Full name"
        static let phone = "Phone number"
        static let phonePlaceholder = "+7 700 123 45 67"
        static let note = "Note · optional"
        static let notePlaceholder = "Preferences or other useful details"
        static let nameRequired = "Enter the client's name"
        static let phoneRequired = "Enter a phone number with 7–15 digits"
        static func duplicatePhone(_ name: String) -> String { "This number already belongs to \(name)." }
        static let noVisits = "No visits yet"
        static let cancel = "Cancel"
        static let done = "Done"
        static let save = "Add client"
        static let discardTitle = "Discard this client?"
        static let discard = "Discard changes"
        static let keepEditing = "Keep editing"
        static let saveError = "Could not add client"
        static let checkDetails = "Check the client's name and phone number."
    }

    enum NewAppointment {
        static let title = "New appointment"
        static let cancel = "Cancel"

        static let client = "Client"
        static let clientPlaceholder = "Choose a client"
        static let service = "Service"
        static let servicePlaceholder = "Choose a service"
        static let noServicesHint = "Add services in My Work first"

        static let date = "Date"
        static let calendarCell = "Calendar"
        static let time = "Time"
        static func slotsFree(_ free: Int, of total: Int) -> String { "\(free) of \(total) free" }

        static let remindClient = "Remind client 2 hours before"
        static let repeatWeekly = "Repeat every 4 weeks"

        static let total = "Total"
        static let create = "Create appointment"

        static let clientSheetTitle = "Client"
        static let serviceSheetTitle = "Service"
        static let datePickerTitle = "Date"
        static let done = "Done"
    }

    enum Notifications {
        static let title = "Alerts"
        static let markAllRead = "Mark all read"
        static let filterAll = "All"
        static let filterRequests = "Requests"
        static let filterCancellations = "Cancellations"
        static let today = "Today"
        static let yesterday = "Yesterday"
        static let confirm = "Confirm"
        static let decline = "Decline"
        static let emptyTitle = "Nothing here"
        static let emptySubtitle = "New requests and updates will show up here"
    }

    enum More {
        static let title = "More"

        static let profileRole = "Specialist"
        static let profileNamePlaceholder = "Your name"

        static let linkLabel = "Booking link"
        static let copy = "Copy"
        static let copied = "Copied"
        static let showQR = "Show QR"
        static let share = "Share"
        static let qrSheetTitle = "Booking page"

        static let myServices = "My services"
        static let workplace = "Workplace"
        static let workSchedule = "Work schedule"
        static let notifications = "Notifications"
        static let bookingPage = "Booking page"

        static let language = "Language"
        static let languageValue = "English"

        static let helpAndSupport = "Help & support"
        static let about = "About"
        static let appVersion = "1.0.0"

        static let logOut = "Log out"
        static let notSet = "Not set"
    }

    enum TabBar {
        static let home = "Home"
        static let schedule = "Schedule"
        static let clients = "Clients"
        static let notifications = "Alerts"
        static let more = "More"
    }
}
