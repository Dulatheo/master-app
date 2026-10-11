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
