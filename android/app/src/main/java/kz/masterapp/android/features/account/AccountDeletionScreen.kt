package kz.masterapp.android.features.account

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import kz.masterapp.android.CodeVerificationType
import kz.masterapp.android.Confirm
import kz.masterapp.android.VerificationCodeStep
import kz.masterapp.android.s

/** The "Delete account" button of the Profile settings page, with its warning. Not part of registration. */
@Composable fun DeleteAccountButton(vm: AccountDeletionViewModel) {
    TextButton(vm::showWarning, Modifier.testTag("delete-account"), enabled = !vm.busy) {
        Text(s("account.deleteButton"), color = MaterialTheme.colorScheme.error)
    }
    if (vm.warning) Confirm(s("account.deleteWarningTitle"), s("account.deleteWarningMessage"), s("account.deleteWarningConfirm"),
        vm::dismissWarning, vm::continueToCode)
}

/** The shared code step with the deletion type; Back returns to Profile. */
@Composable fun AccountDeletionCodeScreen(vm: AccountDeletionViewModel) {
    VerificationCodeStep(CodeVerificationType.DeleteAccount, vm.phone, vm.challengeId, vm.retryAt, vm.busy,
        onConfirm = vm::confirm, onResend = vm::requestCode, onBack = vm::close)
}
