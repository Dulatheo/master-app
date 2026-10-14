package kz.masterapp.android

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.ContactsContract
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowContentResolver

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DeviceContactsTest {
    @Test fun loadsEveryPhoneOffCallerThreadAndSearchesNamesAndFormattedNumbers() = runBlocking {
        val callerThread = Thread.currentThread().id
        var queryThread = callerThread
        var closed = false
        val provider = object : ContentProvider() {
            override fun onCreate() = true
            override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
                queryThread = Thread.currentThread().id
                return object : MatrixCursor(projection!!) {
                    override fun close() { closed = true; super.close() }
                }.apply {
                    addRow(arrayOf(1L, "Айгерим", "+7 (701) 111-22-33"))
                    addRow(arrayOf(2L, "Айгерим", "+7 (702) 444-55-66"))
                    addRow(arrayOf(3L, "Без номера", ""))
                    addRow(arrayOf(4L, "", "+7 777 123 45 67"))
                }
            }
            override fun getType(uri: Uri): String? = null
            override fun insert(uri: Uri, values: ContentValues?): Uri? = null
            override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
            override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
        }
        ShadowContentResolver.registerProviderInternal(ContactsContract.AUTHORITY, provider)
        val rows = readDevicePhones(ApplicationProvider.getApplicationContext<Context>())
        assertNotEquals(callerThread, queryThread)
        assertTrue(closed)
        assertEquals(3, rows.size)
        assertEquals(3, rows.map { it.id }.distinct().size)
        assertEquals(2, filterDevicePhones(rows, "айГЕРим").size)
        assertEquals("+7 (702) 444-55-66", filterDevicePhones(rows, "702444").single().phone)
        assertTrue(filterDevicePhones(rows, "не найден").isEmpty())
        assertEquals(rows, filterDevicePhones(rows, "   "))
    }
}
