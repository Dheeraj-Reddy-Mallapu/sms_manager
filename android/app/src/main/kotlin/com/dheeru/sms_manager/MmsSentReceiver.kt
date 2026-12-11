package com.dheeru.sms_manager

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Telephony
import android.telephony.SmsManager
import android.util.Log
import java.io.File

class MmsSentReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "MmsSentReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != MmsHelper.ACTION_MMS_SENT) return

        val mmsUriStr = intent.getStringExtra("mms_uri") ?: ""
        val pduPath = intent.getStringExtra("pdu_path")
        val isSuccess = resultCode == Activity.RESULT_OK
        val httpStatus = intent.getIntExtra(SmsManager.EXTRA_MMS_HTTP_STATUS, -1)

        val pendingResult = goAsync()
        Thread {
            try {
                if (!pduPath.isNullOrBlank()) {
                    try {
                        File(pduPath).delete()
                    } catch (_: Exception) {
                    }
                }

                if (mmsUriStr.isNotEmpty()) {
                    val mmsUri = Uri.parse(mmsUriStr)
                    val values = ContentValues().apply {
                        put(
                            Telephony.Mms.MESSAGE_BOX,
                            if (isSuccess) Telephony.Mms.MESSAGE_BOX_SENT else Telephony.Mms.MESSAGE_BOX_FAILED
                        )
                        if (!isSuccess) {
                            put(
                                Telephony.Mms.RESPONSE_TEXT,
                                "Carrier MMS failed (code=$resultCode, http=$httpStatus). In India, verify mobile data & carrier MMS support."
                            )
                        }
                    }
                    context.contentResolver.update(mmsUri, values, null, null)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Error updating sent MMS state: ${e.message}")
            } finally {
                pendingResult.finish()
            }
        }.start()
    }
}
