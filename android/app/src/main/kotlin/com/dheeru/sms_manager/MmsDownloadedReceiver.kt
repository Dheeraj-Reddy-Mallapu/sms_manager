package com.dheeru.sms_manager

import android.app.Activity
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.Telephony
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import java.io.File

class MmsDownloadedReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "MmsDownloadedReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != MmsHelper.ACTION_MMS_DOWNLOADED) return

        val oldMmsId = intent.getLongExtra("mms_id", -1L)
        val pduPath = intent.getStringExtra("pdu_path") ?: return
        val subId = intent.getIntExtra("sub_id", -1)

        val pendingResult = goAsync()
        Thread {
            try {
                val pduFile = File(pduPath)
                if (resultCode != Activity.RESULT_OK || !pduFile.exists()) {
                    Log.w(TAG, "MMS download failed: resultCode=$resultCode")
                    if (oldMmsId > 0) {
                        val cv = ContentValues().apply {
                            put(Telephony.Mms.STATUS, 135) // Deferred / failed download
                        }
                        context.contentResolver.update(
                            ContentUris.withAppendedId(Telephony.Mms.CONTENT_URI, oldMmsId),
                            cv, null, null
                        )
                    }
                    return@Thread
                }

                val pduBytes = pduFile.readBytes()
                try {
                    pduFile.delete()
                } catch (_: Exception) {
                }

                val parsed = MmsPduHelper.parse(pduBytes) ?: return@Thread
                val sender = parsed.from?.takeIf { it.isNotBlank() } ?: "Unknown"
                val allParticipants = (listOf(sender) + parsed.to + parsed.cc)
                    .map { it.trim() }
                    .filter { it.isNotBlank() }
                    .toSet()

                val threadId = if (allParticipants.size > 1) {
                    Telephony.Threads.getOrCreateThreadId(context, allParticipants)
                } else {
                    Telephony.Threads.getOrCreateThreadId(context, sender)
                }

                // Replace the placeholder M-Notification.ind row
                if (oldMmsId > 0) {
                    context.contentResolver.delete(
                        ContentUris.withAppendedId(Telephony.Mms.CONTENT_URI, oldMmsId),
                        null, null
                    )
                }

                val newMmsId = MmsHelper.insertMmsIntoProvider(
                    context = context,
                    uri = Telephony.Mms.Inbox.CONTENT_URI,
                    threadId = threadId,
                    messageBox = Telephony.Mms.MESSAGE_BOX_INBOX,
                    messageType = MmsPduHelper.MESSAGE_TYPE_RETRIEVE_CONF,
                    dateSeconds = parsed.dateSeconds,
                    read = 0,
                    from = sender,
                    toList = parsed.to,
                    ccList = parsed.cc,
                    subject = parsed.subject,
                    contentType = parsed.contentType,
                    parts = parsed.parts,
                    subscriptionId = subId
                )

                val details = if (newMmsId > 0) MmsHelper.readMmsDetails(context, newMmsId) else null
                val snippet = if (details != null) {
                    MmsHelper.snippetForMms(parsed.subject, details, MmsPduHelper.MESSAGE_TYPE_RETRIEVE_CONF)
                } else {
                    parsed.subject ?: "[MMS]"
                }

                val payload = mapOf(
                    "threadId" to threadId,
                    "address" to sender,
                    "body" to snippet,
                    "date" to (parsed.dateSeconds * 1000L),
                    "isMms" to true
                )
                Handler(Looper.getMainLooper()).post {
                    try {
                        SmsReceiver.incomingSink?.success(payload)
                    } catch (_: Exception) {
                    }
                }

                if (MainActivity.activeThreadId != threadId) {
                    showMmsNotification(context, sender, snippet, threadId, parsed, newMmsId)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed processing downloaded MMS", e)
            } finally {
                pendingResult.finish()
            }
        }.start()
    }

    private fun showMmsNotification(
        context: Context,
        sender: String,
        snippet: String,
        threadId: Long,
        parsed: MmsPduHelper.ParsedMms,
        newMmsId: Long
    ) {
        SmsReceiver.createNotificationChannel(context)
        val displayName = resolveDisplayName(context, sender) ?: sender
        val notifId = threadId.toInt()
        val deepLink = if (newMmsId > 0) {
            "app://smsmanager/home/conversation/$threadId?messageId=${-newMmsId}"
        } else {
            "app://smsmanager/home/conversation/$threadId"
        }
        val openIntent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLink)).apply {
            setClass(context, MainActivity::class.java)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPending = PendingIntent.getActivity(
            context, notifId * 10, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(context, SmsReceiver.CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(displayName)
            .setContentText(snippet)
            .setWhen(parsed.dateSeconds * 1000L)
            .setShowWhen(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setContentIntent(openPending)

        val imagePart = parsed.parts.firstOrNull { it.contentType.startsWith("image/", ignoreCase = true) }
        if (imagePart != null) {
            val bmp = BitmapFactory.decodeByteArray(imagePart.data, 0, imagePart.data.size)
            if (bmp != null) {
                builder.setStyle(
                    NotificationCompat.BigPictureStyle()
                        .bigPicture(bmp)
                        .setSummaryText(snippet)
                )
            }
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        ) {
            NotificationManagerCompat.from(context).notify(notifId, builder.build())
        }
    }

    private fun resolveDisplayName(context: Context, address: String): String? {
        return try {
            val uri = Uri.withAppendedPath(
                ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
                Uri.encode(address)
            )
            context.contentResolver.query(
                uri,
                arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME),
                null, null, null
            )?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }
}
