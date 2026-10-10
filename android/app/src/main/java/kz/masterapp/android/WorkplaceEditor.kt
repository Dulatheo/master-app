package kz.masterapp.android

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import kz.masterapp.core.Profile

@Composable fun WorkplaceEditor(profile: Profile, onChange: (Profile) -> Unit) {
    Hint(s("registration.workplaceSubtitle"))
    FormCard {
        FormFieldRow(s("registration.city"), profile.city, s("registration.cityPlaceholder"), { onChange(profile.copy(city = it)) }, Modifier.testTag("workplace-city"))
        FormRowDivider()
        FormFieldRow(s("registration.region"), profile.region, s("registration.regionPlaceholder"), { onChange(profile.copy(region = it)) })
        FormRowDivider()
        FormFieldRow(s("registration.address"), profile.address, s("registration.addressPlaceholder"), { onChange(profile.copy(address = it)) }, maxLength = 300)
        FormRowDivider()
        FormFieldRow(s("registration.apartment"), profile.apartment, s("registration.apartmentPlaceholder"), { onChange(profile.copy(apartment = it)) }, maxLength = 50)
        FormRowDivider()
        Row {
            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.floor"), profile.floor, s("registration.dashPlaceholder"), { onChange(profile.copy(floor = it)) }, Modifier.testTag("workplace-floor"), maxLength = 50) }
            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.entrance"), profile.entrance, s("registration.dashPlaceholder"), { onChange(profile.copy(entrance = it)) }, Modifier.testTag("workplace-entrance"), maxLength = 50) }
        }
    }
    FormCard {
        FormFieldRow(s("registration.additionalInfo"), profile.additionalInfo, s("registration.additionalInfoPlaceholder"),
            { onChange(profile.copy(additionalInfo = it)) }, maxLength = 2000, imeAction = ImeAction.Default, multiline = true)
    }
}
