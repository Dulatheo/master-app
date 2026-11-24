package kz.masterapp.android

import org.junit.Assert.*
import org.junit.Test

/** The manual WhatsApp reminder from an upcoming booking's sheet. */
class ClientReminderTest {
    private val template = "Здравствуйте, %1\$@! Напоминаю, что вы записаны ко мне на %2\$@ в %3\$@ — %4\$@."
    private val addressTemplate = "Адрес: %@"

    @Test fun messageGreetsByFirstNameAndNamesTheVisit() {
        val text = clientReminderMessage("Айсулу Т.", "четверг, 3 сентября", "12:00", "Окрашивание корней", null, template, addressTemplate)
        assertEquals("Здравствуйте, Айсулу! Напоминаю, что вы записаны ко мне на четверг, 3 сентября в 12:00 — Окрашивание корней.", text)
    }

    @Test fun addressGoesOnItsOwnLine() {
        val text = clientReminderMessage("Айсулу", "четверг, 3 сентября", "12:00", "Стрижка", "Абая 10", template, addressTemplate)
        assertTrue(text.endsWith("— Стрижка.\nАдрес: Абая 10"))
    }

    @Test fun linkHasTheDigitsAndTheEncodedText() {
        assertEquals("https://wa.me/77081205561?text=a%20b", clientReminderUrl("+7 708 120 55 61", "a b"))
        assertNull(clientReminderUrl("", "a b"))
    }
}
