package kz.masterapp.android

import kz.masterapp.android.features.support.supportEmailUrl
import kz.masterapp.android.features.support.supportPageUrl
import kz.masterapp.android.features.support.supportWhatsappUrl
import kz.masterapp.core.SupportContacts
import kz.masterapp.core.SupportPages
import org.junit.Assert.*
import org.junit.Test

/** The links the "Help & support" sheet opens; the iOS SupportViewModelTests check the same strings. */
class SupportLinksTest {
    private val contacts = SupportContacts("+77000000000", "support@example.com", "10:00–20:00 (GMT+5)",
        SupportPages("https://jazu.me/support/", "https://jazu.me/kk/support/", "https://jazu.me/en/support/"))

    @Test fun whatsappLinkHasTheDigitsAndTheEncodedText() {
        assertEquals("https://wa.me/77000000000?text=%D0%9F%D0%B8%D1%88%D1%83%20%D0%BF%D0%BE%20%D0%BF%D0%BE%D0%B2%D0%BE%D0%B4%D1%83%20%D0%BF%D1%80%D0%B8%D0%BB%D0%BE%D0%B6%D0%B5%D0%BD%D0%B8%D1%8F%20Jazu.",
            supportWhatsappUrl(contacts, "Пишу по поводу приложения Jazu."))
        assertEquals("https://wa.me/77000000000?text=a%26b%3Dc%2Bd%3F", supportWhatsappUrl(contacts, "a&b=c+d?"))
        assertNull(supportWhatsappUrl(contacts.copy(whatsapp = ""), "text"))
    }
    @Test fun emailLinkHasTheSubject() {
        assertEquals("mailto:support@example.com?subject=Question%20about%20the%20Jazu%20app", supportEmailUrl(contacts, "Question about the Jazu app"))
    }
    @Test fun pageFollowsTheAppLanguage() {
        assertEquals("https://jazu.me/support/", supportPageUrl(contacts, "ru"))
        assertEquals("https://jazu.me/kk/support/", supportPageUrl(contacts, "kk"))
        assertEquals("https://jazu.me/en/support/", supportPageUrl(contacts, "de"))
    }
}
