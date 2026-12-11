package com.dheeru.sms_manager

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import android.util.Log

class MmsReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "MmsReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.WAP_PUSH_DELIVER_ACTION) return
        val data = intent.getByteArrayExtra("data") ?: return
        if (data.isEmpty()) return

        val subId = intent.getIntExtra("subscription", -1).let {
            if (it != -1) it else intent.getIntExtra("android.telephony.extra.SUBSCRIPTION_INDEX", -1)
        }

        val pendingResult = goAsync()
        Thread {
            try {
                val parsed = MmsPduHelper.parse(data) ?: return@Thread
                val sender = parsed.from?.takeIf { it.isNotBlank() } ?: "Unknown"
                val threadId = Telephony.Threads.getOrCreateThreadId(context, sender)

                // Store incoming M-Notification.ind (or retrieved MMS) in provider
                val mmsId = MmsHelper.insertMmsIntoProvider(
                    context = context,
                    uri = Telephony.Mms.Inbox.CONTENT_URI,
                    threadId = threadId,
                    messageBox = Telephony.Mms.MESSAGE_BOX_INBOX,
                    messageType = parsed.messageType.let {
                        if (it != 0) it else MmsPduHelper.MESSAGE_TYPE_NOTIFICATION_IND
                    },
                    dateSeconds = parsed.dateSeconds,
                    read = 0,
                    from = sender,
                    toList = parsed.to,
                    ccList = parsed.cc,
                    subject = parsed.subject,
                    contentType = parsed.contentType,
                    parts = parsed.parts,
                    subscriptionId = subId,
                    contentLocation = parsed.contentLocation
                )

                // Trigger automatic carrier download if Content-Location is present
                val loc = parsed.contentLocation
                if (mmsId > 0 && !loc.isNullOrBlank()) {
                    try {
                        MmsHelper.downloadMms(
                            context = context,
                            mmsId = mmsId,
                            contentLocation = loc,
                            subscriptionId = if (subId >= 0) subId else null
                        )
                    } catch (e: Exception) {
                        Log.w(TAG, "Auto MMS download failed to start: ${e.message}")
                    }
                }

                // Notify Flutter UI immediately of the incoming MMS placeholder/message
                val payload = mapOf(
                    "threadId" to threadId,
                    "address" to sender,
                    "body" to (parsed.subject?.takeIf { it.isNotBlank() } ?: "[MMS] Downloading..."),
                    "date" to (parsed.dateSeconds * 1000L),
                    "isMms" to true
                )
                Handler(Looper.getMainLooper()).post {
                    try {
                        SmsReceiver.incomingSink?.success(payload)
                    } catch (_: Exception) {
                    }
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed handling incoming WAP push MMS", e)
            } finally {
                pendingResult.finish()
            }
        }.start()
    }
}
