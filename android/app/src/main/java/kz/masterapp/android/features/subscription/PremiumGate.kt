package kz.masterapp.android.features.subscription

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.Mint
import kz.masterapp.android.s

private val BadgeText = Color(0xFF0B7A58)

/** "Premium" with a lock, next to a feature the master's plan does not include (iOS `PremiumBadge`). */
@Composable fun PremiumBadge(modifier: Modifier = Modifier) {
    Row(modifier.clip(CircleShape).background(Mint).padding(horizontal = 8.dp, vertical = 3.dp).testTag("premium-badge"),
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Lock, null, Modifier.size(10.dp), tint = BadgeText)
        Text(s("premium.badge"), color = BadgeText, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}
