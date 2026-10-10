import Foundation

/// Display/editing model for one catalog service. Live profiles retain the
/// server ID; registration and previews can also create new draft services.
struct MockService: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var duration: String
    var price: String
}

/// Localized suggestions for beauty professionals and common scheduling options.
enum RegistrationMocks {
    static var durationOptions: [String] {
        [
            L("registrationMocks.duration30min"),
            L("registrationMocks.duration45min"),
            L("registrationMocks.duration1h"),
            L("registrationMocks.duration1h30min"),
            L("registrationMocks.duration2h"),
            L("registrationMocks.duration3h"),
        ]
    }

    static var beautyServices: [String] {
        [
            L("registrationMocks.serviceHaircut"),
            L("registrationMocks.serviceHairColoring"),
            L("registrationMocks.serviceStyling"),
            L("registrationMocks.serviceManicure"),
            L("registrationMocks.servicePedicure"),
            L("registrationMocks.serviceBrowsLashes"),
        ]
    }

    static var weekdaySymbols: [String] {
        [
            L("weekday.mon"), L("weekday.tue"), L("weekday.wed"), L("weekday.thu"),
            L("weekday.fri"), L("weekday.sat"), L("weekday.sun"),
        ]
    }
}
