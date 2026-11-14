import Foundation

/// `SupportViewModel` over the mock repository: loading, a failed load and its retry, and the links it builds.
@main
struct SupportViewModelTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() async {
        let repository = MockSupportRepository()
        repository.error = BackendError.connection
        let model = SupportViewModel(repository: repository)
        check(model.state == .loading, "A new model is loading")
        await model.load()
        check(model.state == .failed, "A failed request shows the error state")
        repository.error = nil
        await model.load()
        guard case .loaded(let contacts) = model.state else { return check(false, "A retry loads the contacts") }
        await model.load()
        check(repository.requestCount == 2, "Loaded contacts are not requested again")

        let whatsapp = SupportViewModel.whatsappURL(contacts, message: "Пишу по поводу приложения Jazu.")
        check(whatsapp?.absoluteString == "https://wa.me/77000000000?text=%D0%9F%D0%B8%D1%88%D1%83%20%D0%BF%D0%BE%20%D0%BF%D0%BE%D0%B2%D0%BE%D0%B4%D1%83%20%D0%BF%D1%80%D0%B8%D0%BB%D0%BE%D0%B6%D0%B5%D0%BD%D0%B8%D1%8F%20Jazu.",
              "The WhatsApp link has the number without + and the encoded text: \(whatsapp?.absoluteString ?? "nil")")
        check(SupportViewModel.whatsappURL(contacts, message: "a&b=c+d?")?.absoluteString == "https://wa.me/77000000000?text=a%26b%3Dc%2Bd%3F",
              "Query separators in the text are encoded")
        check(SupportViewModel.emailURL(contacts, subject: "Question about the Jazu app", appLine: "Jazu 1.0 (5) · iOS 18.1")?.absoluteString
              == "mailto:support@example.com?subject=Question%20about%20the%20Jazu%20app&body=%0A%0AJazu%201.0%20%285%29%20%C2%B7%20iOS%2018.1",
              "The email link has the subject and ends with the app line")
        check(SupportViewModel.message("Hello.", appLine: "Jazu 1.0 (5) · iOS 18.1") == "Hello.\n\nJazu 1.0 (5) · iOS 18.1",
              "The WhatsApp text ends with the app line")
        check(AppInfo.supportLine.hasPrefix("Jazu ") && AppInfo.supportLine.contains(" · iOS "), "The app line names the app and the system")
        check(AppInfo.siteURL(language: "kk").absoluteString == "https://jazu.me/", "Kazakh site is the root")
        check(AppInfo.siteURL(language: "ru").absoluteString == "https://jazu.me/ru/", "Russian site")
        check(AppInfo.siteURL(language: "de").absoluteString == "https://jazu.me/en/", "Other languages get the English site")
        let notice = AppInfo.legalNotice("Agree to [Terms](terms) and [Privacy](privacy).", language: "ru")
        check(String(notice.characters) == "Agree to Terms and Privacy.", "The notice reads without the link markup")
        let links = notice.runs.compactMap { $0.link?.absoluteString }
        check(links == ["https://jazu.me/ru/terms/", "https://jazu.me/ru/privacy/"], "The notice links to the pages in the app language: \(links)")
        check(SupportViewModel.pageURL(contacts, language: "kk").absoluteString == "https://jazu.me/support/", "Kazakh page")
        check(SupportViewModel.pageURL(contacts, language: "ru").absoluteString == "https://jazu.me/ru/support/", "Russian page")
        check(SupportViewModel.pageURL(contacts, language: "de").absoluteString == "https://jazu.me/en/support/", "Other languages get English")

        print("SupportViewModel: loading, retry and links passed")
    }
}
