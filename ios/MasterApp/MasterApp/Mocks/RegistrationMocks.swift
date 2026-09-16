import Foundation

/// Display/editing model for one catalog service. Live profiles retain the
/// server ID; registration and previews can also create new draft services.
struct MockService: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var duration: String
    var price: String
}

/// Static option lists for the Registration flow, matching the
/// prototype's `expOptions` / `specOptions` / `durOptions` / `BY_SPEC`
/// data. Every value is looked up from `Localizable.xcstrings` via `L`
/// (defined in `Resources/Strings.swift`) -- these are app-defined
/// vocabulary (specializations, durations, weekday abbreviations), not
/// user-entered data, so they follow the device language like the rest
/// of the UI. `servicesBySpecialization` is deliberately keyed by the
/// already-localized `specializations` strings, matching how
/// `RegistrationDraft.specialization` stores whichever of those strings
/// was picked -- see `MyWorkStepView`/`AddServiceView`.
///
/// Computed (`static var`, not `static let`): a `static let` would
/// resolve `L(...)` once and cache it for the process's lifetime, so an
/// in-app language switch (see `LocalizationManager`) would never
/// change what these return.
enum RegistrationMocks {
    static var experienceOptions: [String] {
        [
            L("registrationMocks.experienceUnder1"),
            L("registrationMocks.experience1to3"),
            L("registrationMocks.experience3to5"),
            L("registrationMocks.experience5plus"),
        ]
    }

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

    static var specializations: [String] {
        [
            L("registrationMocks.specBeautySalon"),
            L("registrationMocks.specDoctor"),
            L("registrationMocks.specPsychiatrist"),
            L("registrationMocks.specMassageTherapist"),
            L("registrationMocks.specPhotographer"),
            L("registrationMocks.specBusinessConsultant"),
            L("registrationMocks.specTrainer"),
        ]
    }

    /// Suggested services per specialization, offered in the service
    /// picker sheet when adding a new service.
    static var servicesBySpecialization: [String: [String]] {
        [
            L("registrationMocks.specBeautySalon"): [
                L("registrationMocks.serviceHaircut"),
                L("registrationMocks.serviceHairColoring"),
                L("registrationMocks.serviceStyling"),
                L("registrationMocks.serviceManicure"),
                L("registrationMocks.servicePedicure"),
                L("registrationMocks.serviceBrowsLashes"),
            ],
            L("registrationMocks.specDoctor"): [
                L("registrationMocks.serviceInitialVisit"),
                L("registrationMocks.serviceFollowUpVisit"),
                L("registrationMocks.serviceOnlineConsultation"),
                L("registrationMocks.serviceCheckUp"),
            ],
            L("registrationMocks.specPsychiatrist"): [
                L("registrationMocks.serviceInitialConsultation"),
                L("registrationMocks.serviceFollowUpSession"),
                L("registrationMocks.serviceOnlineSession"),
                L("registrationMocks.serviceAssessment"),
            ],
            L("registrationMocks.specMassageTherapist"): [
                L("registrationMocks.serviceRelaxingMassage"),
                L("registrationMocks.serviceDeepTissueMassage"),
                L("registrationMocks.serviceSportsMassage"),
                L("registrationMocks.serviceBackNeckMassage"),
            ],
            L("registrationMocks.specPhotographer"): [
                L("registrationMocks.servicePortraitSession"),
                L("registrationMocks.serviceFamilyPhotoshoot"),
                L("registrationMocks.serviceEventCoverage"),
                L("registrationMocks.servicePhotoRetouching"),
            ],
            L("registrationMocks.specBusinessConsultant"): [
                L("registrationMocks.serviceStrategySession"),
                L("registrationMocks.serviceBusinessAudit"),
                L("registrationMocks.serviceOnlineConsultation"),
                L("registrationMocks.serviceFollowUpSession"),
            ],
            L("registrationMocks.specTrainer"): [
                L("registrationMocks.servicePersonalTraining"),
                L("registrationMocks.serviceGroupClass"),
                L("registrationMocks.serviceOnlineCoaching"),
                L("registrationMocks.serviceFitnessAssessment"),
            ],
        ]
    }

    static var weekdaySymbols: [String] {
        [
            L("weekday.mon"), L("weekday.tue"), L("weekday.wed"), L("weekday.thu"),
            L("weekday.fri"), L("weekday.sat"), L("weekday.sun"),
        ]
    }
}
