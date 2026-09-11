import Foundation

/// One row in "My services" / added via "Add service" — in-memory only,
/// built up over the course of Registration.
struct MockService: Identifiable, Equatable {
    let id = UUID()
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
enum RegistrationMocks {
    static let experienceOptions = [
        L("registrationMocks.experienceUnder1"),
        L("registrationMocks.experience1to3"),
        L("registrationMocks.experience3to5"),
        L("registrationMocks.experience5plus"),
    ]

    static let durationOptions = [
        L("registrationMocks.duration30min"),
        L("registrationMocks.duration45min"),
        L("registrationMocks.duration1h"),
        L("registrationMocks.duration1h30min"),
        L("registrationMocks.duration2h"),
        L("registrationMocks.duration3h"),
    ]

    static let specializations = [
        L("registrationMocks.specBeautySalon"),
        L("registrationMocks.specDoctor"),
        L("registrationMocks.specPsychiatrist"),
        L("registrationMocks.specMassageTherapist"),
        L("registrationMocks.specPhotographer"),
        L("registrationMocks.specBusinessConsultant"),
        L("registrationMocks.specTrainer"),
    ]

    /// Suggested services per specialization, offered in the service
    /// picker sheet when adding a new service.
    static let servicesBySpecialization: [String: [String]] = [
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

    static let weekdaySymbols = [
        L("weekday.mon"), L("weekday.tue"), L("weekday.wed"), L("weekday.thu"),
        L("weekday.fri"), L("weekday.sat"), L("weekday.sun"),
    ]
}
