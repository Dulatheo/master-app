package kz.masterapp.android

import androidx.compose.ui.text.AnnotatedString
import org.junit.Assert.*
import org.junit.Test

class PhoneMaskTest {
    @Test fun acceptsPastedInternationalAndNationalNumbers() {
        assertEquals("7000000001", nationalPhone("+7 (700) 000-00-01"))
        assertEquals("7000000001", nationalPhone("8 700 000 00 01"))
        assertEquals("7000000001", nationalPhone("7000000001"))
        assertEquals("", nationalPhone("abc"))
    }
    @Test fun contactFormattingAcceptsLocalPasteAndPreservesOtherCountryCodes() {
        listOf("7771234567", "87771234567", "77771234567", "+7 (777) 123-45-67").forEach {
            assertEquals("+7 (777) 123 - 45 - 67", contactPhoneFormat(it))
        }
        assertEquals("+12025550123", contactPhoneFormat("+12025550123"))
        assertEquals("", contactPhoneFormat(""))
        listOf("", "+", "+7", "+7 (777", "+7 (777) 123 - 45 - 67").forEach {
            assertEquals(contactPhoneFormat(it), contactPhoneFormat(contactPhoneFormat(it)))
        }
    }
    @Test fun contactImportedNumberErasesToEmptyAndCanBeRetyped() {
        // The "add from contacts" sheet re-masks every edit, like its onValueChange does.
        fun edit(value: String) = KazakhPhone.mask(KazakhPhone.digitsFromInput(value))
        listOf("+7 778 388 34 34", "8 778 388 34 34", "+7\u00A0(778)\u00A0388-34-34", "77783883434", "778 388 34 34").forEach {
            assertEquals(it, "7783883434", KazakhPhone.digitsFromContact(it))
        }
        var field = KazakhPhone.mask(KazakhPhone.digitsFromContact("+7 778 388 34 34"))
        assertEquals("+7 (778) 388-34-34", field)
        var steps = 0
        while (field.isNotEmpty()) {
            val digitsBefore = KazakhPhone.digitsFromInput(field).length
            field = edit(field.dropLast(1))
            assertEquals("backspace left $field", digitsBefore - 1, KazakhPhone.digitsFromInput(field).length)
            steps++
        }
        assertEquals(10, steps)
        "7783883434".forEach { field = edit(field + it) }
        assertEquals("+7 (778) 388-34-34", field)
        assertEquals("", edit("8"))
        assertEquals("+7 (7", edit("87"))
        listOf("", "+7 (7", "+7 (778", "+7 (778) 3", "+7 (778) 388-3", field).forEach { assertEquals(it, edit(it)) }
    }
    @Test fun cursorOffsetsRemainValidForEveryPartialNumber() {
        val number = "7000000001"
        for (length in 0..10) {
            val result = KazakhstanPhoneMask().filter(AnnotatedString(number.take(length)))
            for (offset in 0..length) {
                val transformed = result.offsetMapping.originalToTransformed(offset)
                assertTrue(transformed in 0..result.text.length)
                assertEquals(offset, result.offsetMapping.transformedToOriginal(transformed))
            }
            for (offset in 0..result.text.length) assertTrue(result.offsetMapping.transformedToOriginal(offset) in 0..length)
        }
        assertEquals("(700) 000 - 00 - 01", KazakhstanPhoneMask().filter(AnnotatedString(number)).text.text)
    }
}
