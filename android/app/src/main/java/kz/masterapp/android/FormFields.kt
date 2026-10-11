package kz.masterapp.android

import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.sp
import java.util.Locale
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

/** Shared borderless form row: persistent label above the editable value. */
@Composable fun FormFieldRow(
    label: String, value: String, placeholder: String, onValue: (String) -> Unit,
    modifier: Modifier = Modifier, type: KeyboardType = KeyboardType.Text,
    maxLength: Int = 100, imeAction: ImeAction = ImeAction.Next,
    multiline: Boolean = false,
    textStyle: androidx.compose.ui.text.TextStyle = MaterialTheme.typography.bodyLarge,
    visualTransformation: androidx.compose.ui.text.input.VisualTransformation = androidx.compose.ui.text.input.VisualTransformation.None,
) {
    val focus = LocalFocusManager.current
    FormRow(label) {
        BasicTextField(
            value, { if (it.length <= maxLength) onValue(it) },
            modifier.fillMaxWidth().semantics { contentDescription = label },
            visualTransformation = visualTransformation,
            singleLine = !multiline, minLines = if (multiline) 3 else 1,
            textStyle = textStyle.copy(color = MaterialTheme.colorScheme.onSurface, fontWeight = if (multiline) FontWeight.Normal else FontWeight.SemiBold),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = KeyboardOptions(keyboardType = type, imeAction = imeAction,
                capitalization = if (type == KeyboardType.Email) KeyboardCapitalization.None else KeyboardCapitalization.Words),
            keyboardActions = KeyboardActions(onNext = { focus.moveFocus(FocusDirection.Down) }, onDone = { focus.clearFocus() }),
            decorationBox = { field -> Box { if (value.isEmpty()) Text(placeholder, color = Muted, style = textStyle); field() } },
        )
    }
}

@Composable fun FormRow(label: String, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
        .heightIn(min = 76.dp).padding(horizontal = 16.dp, vertical = 13.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        FormLabel(label)
        content()
    }
}

@Composable fun FormRowDivider() = HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)

@Composable fun FormLabel(label: String) = Text(label.uppercase(Locale.forLanguageTag(LocalLanguage.current)),
    style = MaterialTheme.typography.labelMedium.copy(letterSpacing = 1.2.sp), color = Muted)

@Composable fun FormCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surface) {
        Column(content = content)
    }
}

@Composable fun FormDisclosureRow(label: String, value: String, modifier: Modifier = Modifier,
    placeholder: Boolean = false, onClick: () -> Unit) {
    FormRow(label, modifier, onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(value, Modifier.weight(1f), color = if (placeholder) Muted else Ink,
                style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Muted)
        }
    }
}
