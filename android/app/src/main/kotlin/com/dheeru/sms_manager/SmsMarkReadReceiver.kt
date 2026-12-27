package com.dheeru.sms_manager

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.ContentValues
import android.provider.Telephony
import androidx.core.app.NotificationManagerCompat

class SmsMarkReadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val address = intent.getStringExtra("address")
        val threadId = intent.getLongExtra("thread_id", -1L)
        val notificationId = intent.getIntExtra("notification_id", -1)

        if (threadId != -1L || address != null) {
            val pendingResult = goAsync()
            Thread {
                try {
                    val values = ContentValues().apply {
                        put(Telephony.Sms.READ, 1)
                    }
                    if (threadId != -1L) {
                        context.contentResolver.update(
                            Telephony.Sms.Inbox.CONTENT_URI,
                            values,
                            "${Telephony.Sms.THREAD_ID} = ? AND ${Telephony.Sms.READ} = 0",
                            arrayOf(threadId.toString())
                        )
                        try {
                            val mmsValues = ContentValues().apply {
                                put(Telephony.Mms.READ, 1)
                            }
                            context.contentResolver.update(
                                Telephony.Mms.Inbox.CONTENT_URI,
                                mmsValues,
                                "${Telephony.Mms.THREAD_ID} = ? AND ${Telephony.Mms.READ} = 0",
                                arrayOf(threadId.toString())
                            )
                        } catch (_: Exception) {
                        }
                    } else if (address != null) {
                        context.contentResolver.update(
                            Telephony.Sms.Inbox.CONTENT_URI,
                            values,
                            "${Telephony.Sms.ADDRESS} = ? AND ${Telephony.Sms.READ} = 0",
                            arrayOf(address)
                        )
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                } finally {
                    pendingResult.finish()
                }
            }.start()
        }

        if (notificationId != -1) {
            NotificationManagerCompat.from(context).cancel(notificationId)
        }
    }
}
