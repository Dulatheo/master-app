package kz.masterapp.android

import kz.masterapp.android.features.support.supportEmailUrl
import kz.masterapp.android.features.support.NoticePart
import kz.masterapp.android.features.support.legalNoticeParts
import kz.masterapp.android.features.support.siteUrl
import kz.masterapp.android.features.support.supportMessage
import kz.masterapp.android.features.support.supportPageUrl
import kz.masterapp.android.features.support.supportWhatsappUrl
import kz.masterapp.core.SupportContacts
import kz.masterapp.core.SupportPages
import org.junit.Assert.*
import org.junit.Test

/** The links the "Help & support" sheet opens; the iOS SupportViewModelTests check the same strings. */
class SupportLinksTest {
    private val contacts = SupportContacts("+77000000000", "support@example.com", "10:00–20:00 (GMT+5)",
        SupportPages("https://jazu.me/ru/support/", "https://jazu.me/support/", "https://jazu.me/en/support/"))

    @Test fun whatsappLinkHasTheDigitsAndTheEncodedText() {
        assertEquals("https://wa.me/77000000000?text=%D0%9F%D0%B8%D1%88%D1%83%20%D0%BF%D0%BE%20%D0%BF%D0%BE%D0%B2%D0%BE%D0%B4%D1%83%20%D0%BF%D1%80%D0%B8%D0%BB%D0%BE%D0%B6%D0%B5%D0%BD%D0%B8%D1%8F%20Jazu.",
            supportWhatsappUrl(contacts, "Пишу по поводу приложения Jazu."))
        assertEquals("https://wa.me/77000000000?text=a%26b%3Dc%2Bd%3F", supportWhatsappUrl(contacts, "a&b=c+d?"))
        assertNull(supportWhatsappUrl(contacts.copy(whatsapp = ""), "text"))
    }
    @Test fun emailLinkHasTheSubject() {
        assertEquals("mailto:support@example.com?subject=Question%20about%20the%20Jazu%20app&body=%0A%0AJazu%201.0%20%285%29%20%C2%B7%20Android%2014",
            supportEmailUrl(contacts, "Question about the Jazu app", "Jazu 1.0 (5) · Android 14"))
    }
    @Test fun whatsappTextEndsWithTheAppLine() {
        assertEquals("Hello.\n\nJazu 1.0 (5) · Android 14", supportMessage("Hello.", "Jazu 1.0 (5) · Android 14"))
    }
    @Test fun legalNoticeSplitsIntoTextAndLinks() {
        assertEquals(listOf(NoticePart("Agree to "), NoticePart("Terms", "terms"), NoticePart(" and "), NoticePart("Privacy", "privacy"), NoticePart(".")),
            legalNoticeParts("Agree to [Terms](terms) and [Privacy](privacy)."))
        assertEquals(listOf(NoticePart("No links")), legalNoticeParts("No links"))
    }
    @Test fun siteFollowsTheAppLanguage() {
        assertEquals("https://jazu.me/", siteUrl("kk"))
        assertEquals("https://jazu.me/ru/", siteUrl("ru"))
        assertEquals("https://jazu.me/en/", siteUrl("de"))
    }
    @Test fun pageFollowsTheAppLanguage() {
        assertEquals("https://jazu.me/ru/support/", supportPageUrl(contacts, "ru"))
        assertEquals("https://jazu.me/support/", supportPageUrl(contacts, "kk"))
        assertEquals("https://jazu.me/en/support/", supportPageUrl(contacts, "de"))
    }
}
