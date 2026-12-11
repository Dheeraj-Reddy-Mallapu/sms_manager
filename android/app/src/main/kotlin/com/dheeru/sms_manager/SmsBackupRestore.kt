package com.dheeru.sms_manager

import android.content.ContentValues
import android.content.Context
import android.provider.Telephony
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.io.BufferedWriter
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter

object SmsBackupRestore {
    private const val TAG = "SmsBackupRestore"

    suspend fun exportToXml(context: Context): String = withContext(Dispatchers.IO) {
        val backupFile = File(context.cacheDir, "sms_backup_${System.currentTimeMillis()}.xml")

        val cursor = context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(
                Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY,
                Telephony.Sms.DATE,
                Telephony.Sms.TYPE,
                Telephony.Sms.READ,
                Telephony.Sms.STATUS,
                Telephony.Sms.LOCKED,
                Telephony.Sms.SUBSCRIPTION_ID
            ),
            null, null, null
        )

        BufferedWriter(OutputStreamWriter(FileOutputStream(backupFile), Charsets.UTF_8)).use { out ->
            out.write("<?xml version='1.0' encoding='UTF-8' standalone='yes' ?>\n")
            out.write("<!--File Created By SMS Manager-->\n")

            val count = cursor?.count ?: 0
            out.write("<smses count=\"$count\">\n")

            cursor?.use { c ->
                val addressIdx = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
                val bodyIdx = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
                val dateIdx = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
                val typeIdx = c.getColumnIndexOrThrow(Telephony.Sms.TYPE)
                val readIdx = c.getColumnIndexOrThrow(Telephony.Sms.READ)
                val statusIdx = c.getColumnIndex(Telephony.Sms.STATUS)
                val lockedIdx = c.getColumnIndex(Telephony.Sms.LOCKED)
                val subIdIdx = c.getColumnIndex(Telephony.Sms.SUBSCRIPTION_ID)

                while (c.moveToNext()) {
                    val address = escapeXml(c.getString(addressIdx) ?: "")
                    val body = escapeXml(c.getString(bodyIdx) ?: "")
                    val date = c.getLong(dateIdx)
                    val type = c.getInt(typeIdx)
                    val read = c.getInt(readIdx)
                    val status = if (statusIdx >= 0 && !c.isNull(statusIdx)) c.getInt(statusIdx) else -1
                    val locked = if (lockedIdx >= 0 && !c.isNull(lockedIdx)) c.getInt(lockedIdx) else 0
                    val subId = if (subIdIdx >= 0 && !c.isNull(subIdIdx)) c.getInt(subIdIdx) else -1

                    out.write("  <sms protocol=\"0\" address=\"$address\" date=\"$date\" type=\"$type\" subject=\"null\" body=\"$body\" toa=\"null\" sc_toa=\"null\" service_center=\"null\" read=\"$read\" status=\"$status\" locked=\"$locked\" sub_id=\"$subId\" />\n")
                }
            }

            out.write("</smses>\n")
            out.flush()
        }

        backupFile.absolutePath
    }

    suspend fun restoreFromXml(context: Context, filePath: String): Int = withContext(Dispatchers.IO) {
        var restoredCount = 0
        try {
            val factory = XmlPullParserFactory.newInstance()
            val parser = factory.newPullParser()
            InputStreamReader(FileInputStream(File(filePath)), Charsets.UTF_8).use { reader ->
                parser.setInput(reader)

                var eventType = parser.eventType
                while (eventType != XmlPullParser.END_DOCUMENT) {
                    if (eventType == XmlPullParser.START_TAG && parser.name == "sms") {
                        val address = parser.getAttributeValue(null, "address") ?: ""
                        val body = parser.getAttributeValue(null, "body") ?: ""
                        val date = parser.getAttributeValue(null, "date")?.toLongOrNull() ?: System.currentTimeMillis()
                        val type = parser.getAttributeValue(null, "type")?.toIntOrNull() ?: 1
                        val read = parser.getAttributeValue(null, "read")?.toIntOrNull() ?: 1
                        val status = parser.getAttributeValue(null, "status")?.toIntOrNull() ?: -1
                        val locked = parser.getAttributeValue(null, "locked")?.toIntOrNull() ?: 0
                        val subId = parser.getAttributeValue(null, "sub_id")?.toIntOrNull() ?: -1

                        val exists = context.contentResolver.query(
                            Telephony.Sms.CONTENT_URI,
                            arrayOf(Telephony.Sms._ID),
                            "${Telephony.Sms.ADDRESS}=? AND ${Telephony.Sms.DATE}=?",
                            arrayOf(address, date.toString()),
                            null
                        )?.use { it.count > 0 } ?: false

                        if (!exists) {
                            val values = ContentValues().apply {
                                put(Telephony.Sms.ADDRESS, address)
                                put(Telephony.Sms.BODY, body)
                                put(Telephony.Sms.DATE, date)
                                put(Telephony.Sms.TYPE, type)
                                put(Telephony.Sms.READ, read)
                                put(Telephony.Sms.STATUS, status)
                                put(Telephony.Sms.LOCKED, locked)
                                if (subId != -1) put(Telephony.Sms.SUBSCRIPTION_ID, subId)
                            }

                            val uri = if (type == Telephony.Sms.MESSAGE_TYPE_INBOX) {
                                Telephony.Sms.Inbox.CONTENT_URI
                            } else if (type == Telephony.Sms.MESSAGE_TYPE_SENT) {
                                Telephony.Sms.Sent.CONTENT_URI
                            } else {
                                Telephony.Sms.CONTENT_URI
                            }

                            context.contentResolver.insert(uri, values)
                            restoredCount++
                        }
                    }
                    eventType = parser.next()
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error restoring from XML", e)
            throw e
        }
        restoredCount
    }

    private fun escapeXml(str: String): String {
        return str.replace("&", "&amp;")
                  .replace("<", "&lt;")
                  .replace(">", "&gt;")
                  .replace("\"", "&quot;")
                  .replace("'", "&apos;")
                  .replace("\n", "&#10;")
                  .replace("\r", "&#13;")
    }
}
