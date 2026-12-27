package com.dheeru.sms_manager

import android.app.Activity
import android.content.Intent
import android.os.Bundle

class ComposeSmsActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val (address, body) = MainActivity.parseSmsIntent(intent)

        // Forward parsed data via a custom action with no data URI so Flutter's
        // deep-link handler (flutter_deeplinking_enabled) does not pass raw
        // sms:/smsto:/mms:/mmsto: URIs into GoRouter.
        val forwardIntent = Intent(this, MainActivity::class.java).apply {
            action = MainActivity.ACTION_COMPOSE_INTENT
            putExtra(MainActivity.EXTRA_COMPOSE_ADDRESS, address)
            putExtra(MainActivity.EXTRA_COMPOSE_BODY, body)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        startActivity(forwardIntent)
        finish()
    }
}
