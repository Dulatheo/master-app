import Foundation

/// Display/editing model for one catalog service. Live profiles retain the
/// server ID; registration and previews can also create new draft services.
struct MockService: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var duration: String
    var price: String
    var color: String? = nil
    var resolvedColor: String { color ?? ServicePalette.defaultColor(for: id) }
}

struct ServiceCatalogSection: Identifiable, Hashable {
    let id: String
    let title: String
    let items: [String]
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

    /// Catalog sections shown in the service picker. Item keys are shared with Android.
    static var serviceCatalog: [ServiceCatalogSection] {
        [
            ("hair", "serviceCatalog.hair", ["registrationMocks.serviceHaircut", "serviceCatalog.menHaircut", "serviceCatalog.kidsHaircut",
                "registrationMocks.serviceHairColoring", "serviceCatalog.highlights", "registrationMocks.serviceStyling",
                "serviceCatalog.hairCare", "serviceCatalog.hairExtensions", "serviceCatalog.braids"]),
            ("nails", "serviceCatalog.nails", ["registrationMocks.serviceManicure", "registrationMocks.servicePedicure", "serviceCatalog.gelPolish",
                "serviceCatalog.nailExtensions", "serviceCatalog.nailDesign", "serviceCatalog.polishRemoval"]),
            ("browsLashes", "registrationMocks.serviceBrowsLashes", ["serviceCatalog.browShaping", "serviceCatalog.browTint",
                "serviceCatalog.browLamination", "serviceCatalog.lashExtensions", "serviceCatalog.lashLamination"]),
            ("face", "serviceCatalog.face", ["serviceCatalog.facialCleansing", "serviceCatalog.peeling", "serviceCatalog.facialCare", "serviceCatalog.facialMassage"]),
            ("makeup", "serviceCatalog.makeup", ["serviceCatalog.dayMakeup", "serviceCatalog.eveningMakeup", "serviceCatalog.weddingMakeup"]),
            ("hairRemoval", "serviceCatalog.hairRemoval", ["serviceCatalog.sugaring", "serviceCatalog.waxing", "serviceCatalog.laserHairRemoval"]),
            ("massage", "serviceCatalog.massage", ["registrationMocks.serviceRelaxingMassage", "registrationMocks.serviceSportsMassage",
                "registrationMocks.serviceDeepTissueMassage", "registrationMocks.serviceBackNeckMassage", "serviceCatalog.anticelluliteMassage"]),
        ].map { ServiceCatalogSection(id: $0.0, title: L($0.1), items: $0.2.map { L($0) }) }
    }

    static var weekdaySymbols: [String] {
        [
            L("weekday.mon"), L("weekday.tue"), L("weekday.wed"), L("weekday.thu"),
            L("weekday.fri"), L("weekday.sat"), L("weekday.sun"),
        ]
    }
}
