package com.digib00age.digib00age

import android.app.Activity
import android.content.Intent
import android.os.Bundle

// Receives "Open With" and hands the file to the app, showing nothing itself. A
// file manager that asks for a result (Google Files does) gets the screen it
// starts placed in its own task, whatever that screen's launch mode, so the app
// opened directly became a second copy inside the file manager. Passed on from
// here, with no result asked for, the file goes to the one already running.
class OpenFileActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(Intent(intent).apply {
            setClass(this@OpenFileActivity, MainActivity::class.java)
            // Only what is needed: a new task, and access to the file.
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                (intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        finish()
    }
}
