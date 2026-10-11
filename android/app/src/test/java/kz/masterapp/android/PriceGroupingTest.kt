package kz.masterapp.android

import androidx.compose.ui.text.AnnotatedString
import org.junit.Assert.*
import org.junit.Test

class PriceGroupingTest {
    @Test fun groupingPreservesDecimalsAndEveryCursorPosition() {
        val cases = mapOf("" to "", "500" to "500", "5000" to "5 000", "1234567" to "1 234 567", "12345.50" to "12 345.50", "12345,50" to "12 345,50")
        for ((raw, expected) in cases) {
            val result = PriceGroupingTransformation().filter(AnnotatedString(raw))
            assertEquals(expected, result.text.text)
            for (offset in 0..raw.length) assertEquals(offset, result.offsetMapping.transformedToOriginal(result.offsetMapping.originalToTransformed(offset)))
            for (offset in 0..expected.length) assertTrue(result.offsetMapping.transformedToOriginal(offset) in 0..raw.length)
        }
    }
}
