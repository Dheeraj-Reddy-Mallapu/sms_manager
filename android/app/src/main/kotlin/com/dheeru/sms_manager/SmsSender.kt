package com.dheeru.sms_manager

import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Telephony
import android.util.Log

object SmsSender {
    private const val TAG = "SmsSender"

    fun sendSms(context: Context, address: String, body: String, subscriptionId: Int?): Int {
        try {
            val smsManager = if (subscriptionId != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    context.getSystemService(android.telephony.SmsManager::class.java).createForSubscriptionId(subscriptionId)
                } else {
                    @Suppress("DEPRECATION")
                    android.telephony.SmsManager.getSmsManagerForSubscriptionId(subscriptionId)
                }
            } else {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    context.getSystemService(android.telephony.SmsManager::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    android.telephony.SmsManager.getDefault()
                }
            }

            val values = ContentValues().apply {
                put(Telephony.Sms.ADDRESS, address)
                put(Telephony.Sms.BODY, body)
                put(Telephony.Sms.DATE, System.currentTimeMillis())
                put(Telephony.Sms.READ, 1)
                put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_OUTBOX)
                if (subscriptionId != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
                    put(Telephony.Sms.SUBSCRIPTION_ID, subscriptionId)
                }
            }
            
            val uri = context.contentResolver.insert(Telephony.Sms.Outbox.CONTENT_URI, values)

            val baseRequestCode = uri?.lastPathSegment?.toIntOrNull() ?: (System.currentTimeMillis().toInt() and 0x00FFFFFF)
            val messageUriString = uri?.toString() ?: ""

            val parts = smsManager.divideMessage(body)
            if (parts.size <= 1) {
                val sentIntent = PendingIntent.getBroadcast(
                    context,
                    baseRequestCode,
                    Intent(context, SmsSentReceiver::class.java).apply {
                        action = "com.dheeru.sms_manager.SMS_SENT"
                        putExtra("message_uri", messageUriString)
                    },
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
                val deliveryIntent = PendingIntent.getBroadcast(
                    context,
                    baseRequestCode,
                    Intent(context, SmsDeliveredReceiver::class.java).apply {
                        action = "com.dheeru.sms_manager.SMS_DELIVERED"
                        putExtra("message_uri", messageUriString)
                    },
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
                smsManager.sendTextMessage(address, null, body, sentIntent, deliveryIntent)
            } else {
                val sentIntents = ArrayList<PendingIntent>(parts.size)
                val deliveryIntents = ArrayList<PendingIntent>(parts.size)
                for (i in parts.indices) {
                    val partReqCode = baseRequestCode * 100 + i
                    sentIntents.add(
                        PendingIntent.getBroadcast(
                            context,
                            partReqCode,
                            Intent(context, SmsSentReceiver::class.java).apply {
                                action = "com.dheeru.sms_manager.SMS_SENT"
                                putExtra("message_uri", messageUriString)
                            },
                            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                        )
                    )
                    deliveryIntents.add(
                        PendingIntent.getBroadcast(
                            context,
                            partReqCode,
                            Intent(context, SmsDeliveredReceiver::class.java).apply {
                                action = "com.dheeru.sms_manager.SMS_DELIVERED"
                                putExtra("message_uri", messageUriString)
                            },
                            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                        )
                    )
                }
                smsManager.sendMultipartTextMessage(address, null, parts, sentIntents, deliveryIntents)
            }

            return uri?.lastPathSegment?.toIntOrNull() ?: 0
        } catch (e: Exception) {
            Log.e(TAG, "Failed to send SMS natively", e)
            throw e
        }
    }
}
