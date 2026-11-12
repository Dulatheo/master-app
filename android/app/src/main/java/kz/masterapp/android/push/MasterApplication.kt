package kz.masterapp.android.push

import android.app.Application

/** Starts Firebase before anything else, so a push that wakes the app finds it running. */
class MasterApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        PushSetup.start(this)
    }
}
