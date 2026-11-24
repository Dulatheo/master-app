package kz.masterapp.android.features.support

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kz.masterapp.android.AppDependencies
import kz.masterapp.core.SupportContacts
import java.net.URLEncoder

/** Loads the support contacts for the "Help & support" sheet. Loaded contacts are kept for the next opening. */
class SupportViewModel(private val repository: SupportRepository?) : ViewModel() {
    sealed interface State {
        data object Loading : State
        data class Loaded(val contacts: SupportContacts) : State
        data object Failed : State
    }

    var state by mutableStateOf<State>(State.Loading); private set

    fun load() {
        if (state is State.Loaded) return
        state = State.Loading
        viewModelScope.launch {
            state = try {
                State.Loaded(repository?.contacts() ?: throw IllegalStateException("No API"))
            } catch (e: CancellationException) { throw e } catch (e: Exception) { State.Failed }
        }
    }
}

/** A wa.me link: it opens the chat in WhatsApp, or WhatsApp's site when the app is not installed. */
fun supportWhatsappUrl(contacts: SupportContacts, message: String): String? {
    val digits = contacts.whatsapp.filter(Char::isDigit)
    return if (digits.isEmpty()) null else "https://wa.me/$digits?text=${queryValue(message)}"
}

/** The email starts with an empty line for the master's text and ends with [appLine]. */
fun supportEmailUrl(contacts: SupportContacts, subject: String, appLine: String): String =
    "mailto:${contacts.email}?subject=${queryValue(subject)}&body=${queryValue("\n\n" + appLine)}"

/** The prefilled WhatsApp text: the greeting, then the app version and platform on their own line. */
fun supportMessage(text: String, appLine: String): String = "$text\n\n$appLine"

/** The support page in the app's language; English for any other language. */
fun supportPageUrl(contacts: SupportContacts, language: String): String = when (language) {
    "ru" -> contacts.pages.ru
    "kk" -> contacts.pages.kk
    else -> contacts.pages.en
}

internal fun queryValue(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")

@Composable fun supportViewModel(dependencies: AppDependencies): SupportViewModel =
    viewModel(factory = viewModelFactory { initializer { SupportViewModel(dependencies.supportRepository) } })
