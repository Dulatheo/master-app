package kz.masterapp.android

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable fun VerificationCodeField(code: String, onChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val label = s("auth.codeTitle")
    BasicTextField(code, { onChange(it.filter { digit -> digit in '0'..'9' }.take(6)) }, modifier.fillMaxWidth().semantics { contentDescription = label },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword), singleLine = true,
        decorationBox = { input ->
            Box {
                Row(Modifier.fillMaxWidth().clearAndSetSemantics { }, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    repeat(6) { index ->
                        Surface(Modifier.weight(1f).height(58.dp).border(2.dp, if (index == code.length) Green else Color.Transparent, RoundedCornerShape(18.dp)),
                            shape = RoundedCornerShape(18.dp), color = Color.White) {
                            Box(contentAlignment = Alignment.Center) { Text(code.getOrNull(index)?.toString().orEmpty(), fontSize = 24.sp, fontWeight = FontWeight.Bold, color = Ink) }
                        }
                    }
                }
                Box(Modifier.size(1.dp).alpha(0f)) { input() }
            }
        })
}

/** Display grouping only: stored text and monetary API values remain unchanged. */
class PriceGroupingTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val raw = text.text
        if (!raw.matches(Regex("[0-9]*([.,][0-9]*)?"))) return TransformedText(text, OffsetMapping.Identity)
        val integerLength = raw.indexOfFirst { it == '.' || it == ',' }.let { if (it < 0) raw.length else it }
        val offsets = IntArray(raw.length + 1)
        val formatted = buildString {
            raw.forEachIndexed { index, char ->
                if (index > 0 && index < integerLength && (integerLength - index) % 3 == 0) append(' ')
                append(char)
                offsets[index + 1] = length
            }
        }
        return TransformedText(AnnotatedString(formatted), object : OffsetMapping {
            override fun originalToTransformed(offset: Int) = offsets[offset.coerceIn(0, raw.length)]
            override fun transformedToOriginal(offset: Int) = formatted.take(offset).count { it != ' ' }.coerceAtMost(raw.length)
        })
    }
}
