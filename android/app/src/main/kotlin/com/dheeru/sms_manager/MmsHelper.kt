package com.dheeru.sms_manager

import android.app.PendingIntent
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Telephony
import android.telephony.SmsManager
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream

object MmsHelper {
    private const val TAG = "MmsHelper"
    const val ACTION_MMS_SENT = "com.dheeru.sms_manager.MMS_SENT"
    const val ACTION_MMS_DOWNLOADED = "com.dheeru.sms_manager.MMS_DOWNLOADED"

    // Indian carriers (Airtel/Vi/BSNL) typically cap MMS PDUs around 300-600 KB.
    private const val MAX_IMAGE_BYTES_INDIA = 450 * 1024
    private const val MAX_IMAGE_DIMENSION = 1280

    data class MmsDetails(
        val textBody: String,
        val from: String?,
        val recipients: List<String>,
        val attachments: List<Map<String, Any?>>
    )

    fun isMobileDataEnabled(context: Context): Boolean {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return true
            val network = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(network) ?: return false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_MMS)
        } catch (_: Exception) {
            true
        }
    }

    fun getSmsManager(context: Context, subscriptionId: Int?): SmsManager {
        return if (subscriptionId != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                context.getSystemService(SmsManager::class.java).createForSubscriptionId(subscriptionId)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getSmsManagerForSubscriptionId(subscriptionId)
            }
        } else {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                context.getSystemService(SmsManager::class.java)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getDefault()
            }
        }
    }

    fun readMmsDetails(context: Context, mmsId: Long): MmsDetails {
        var from: String? = null
        val recipients = mutableListOf<String>()

        try {
            val addrUri = Uri.parse("content://mms/$mmsId/addr")
            context.contentResolver.query(
                addrUri,
                arrayOf(Telephony.Mms.Addr.ADDRESS, Telephony.Mms.Addr.TYPE),
                null, null, null
            )?.use { c ->
                val addrIdx = c.getColumnIndex(Telephony.Mms.Addr.ADDRESS)
                val typeIdx = c.getColumnIndex(Telephony.Mms.Addr.TYPE)
                while (c.moveToNext()) {
                    val addr = if (addrIdx >= 0) c.getString(addrIdx) ?: "" else ""
                    val type = if (typeIdx >= 0) c.getInt(typeIdx) else 0
                    if (addr.isBlank() || addr == "insert-address-token") continue
                    if (type == 137) { // FROM
                        if (from == null) from = addr
                    } else if (type == 151 || type == 130) { // TO / CC
                        if (!recipients.contains(addr)) recipients.add(addr)
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed reading MMS addr for $mmsId: ${e.message}")
        }

        val textParts = mutableListOf<String>()
        val attachments = mutableListOf<Map<String, Any?>>()

        try {
            val partUri = Uri.parse("content://mms/part")
            context.contentResolver.query(
                partUri,
                arrayOf(
                    Telephony.Mms.Part._ID,
                    Telephony.Mms.Part.CONTENT_TYPE,
                    Telephony.Mms.Part.NAME,
                    Telephony.Mms.Part.FILENAME,
                    Telephony.Mms.Part.TEXT,
                    Telephony.Mms.Part._DATA
                ),
                "${Telephony.Mms.Part.MSG_ID} = ?",
                arrayOf(mmsId.toString()),
                "${Telephony.Mms.Part.SEQ} ASC"
            )?.use { c ->
                val idIdx = c.getColumnIndex(Telephony.Mms.Part._ID)
                val ctIdx = c.getColumnIndex(Telephony.Mms.Part.CONTENT_TYPE)
                val nameIdx = c.getColumnIndex(Telephony.Mms.Part.NAME)
                val fnIdx = c.getColumnIndex(Telephony.Mms.Part.FILENAME)
                val textIdx = c.getColumnIndex(Telephony.Mms.Part.TEXT)
                val dataIdx = c.getColumnIndex(Telephony.Mms.Part._DATA)

                while (c.moveToNext()) {
                    val partId = if (idIdx >= 0) c.getLong(idIdx) else continue
                    val ct = if (ctIdx >= 0) (c.getString(ctIdx) ?: "application/octet-stream") else "application/octet-stream"
                    if (ct.equals("application/smil", ignoreCase = true)) continue

                    if (ct.equals("text/plain", ignoreCase = true)) {
                        var txt = if (textIdx >= 0) c.getString(textIdx) else null
                        if (txt == null && dataIdx >= 0 && !c.isNull(dataIdx)) {
                            txt = readPartText(context, partId)
                        }
                        if (!txt.isNullOrBlank()) {
                            textParts.add(txt)
                        }
                    } else {
                        val name = (if (nameIdx >= 0) c.getString(nameIdx) else null)
                            ?: (if (fnIdx >= 0) c.getString(fnIdx) else null)
                            ?: defaultFileNameForMime(ct, partId)
                        attachments.add(
                            mapOf(
                                "partId" to partId,
                                "contentType" to ct,
                                "fileName" to name
                            )
                        )
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed reading MMS parts for $mmsId: ${e.message}")
        }

        return MmsDetails(
            textBody = textParts.joinToString("\n").trim(),
            from = from,
            recipients = recipients,
            attachments = attachments
        )
    }

    fun snippetForMms(subject: String?, details: MmsDetails, mmsMessageType: Int): String {
        if (mmsMessageType == MmsPduHelper.MESSAGE_TYPE_NOTIFICATION_IND && details.attachments.isEmpty() && details.textBody.isEmpty()) {
            return if (!subject.isNullOrBlank()) "[MMS] $subject" else "[MMS] Tap to download"
        }
        if (details.textBody.isNotEmpty()) return details.textBody
        if (!subject.isNullOrBlank()) return subject
        val firstCt = (details.attachments.firstOrNull()?.get("contentType") as? String)?.lowercase() ?: ""
        return when {
            firstCt.startsWith("image/") -> "📷 Photo"
            firstCt.startsWith("video/") -> "🎬 Video"
            firstCt.startsWith("audio/") -> "🎵 Audio"
            firstCt.contains("vcard") -> "👤 Contact card"
            details.attachments.isNotEmpty() -> "📎 Attachment"
            else -> "[MMS]"
        }
    }

    private fun readPartText(context: Context, partId: Long): String? {
        return try {
            val uri = Uri.parse("content://mms/part/$partId")
            context.contentResolver.openInputStream(uri)?.use { stream ->
                stream.bufferedReader(Charsets.UTF_8).readText()
            }
        } catch (_: Exception) {
            null
        }
    }

    fun getMmsPartBytes(context: Context, partId: Long): ByteArray? {
        return try {
            val uri = Uri.parse("content://mms/part/$partId")
            context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
        } catch (e: Exception) {
            Log.w(TAG, "Failed reading MMS part $partId: ${e.message}")
            null
        }
    }

    fun openMmsPart(context: Context, partId: Long, contentType: String, fileName: String?): Boolean {
        val bytes = getMmsPartBytes(context, partId) ?: return false
        val cacheDir = File(context.cacheDir, "mms_open").apply { mkdirs() }
        val safeName = (fileName?.takeIf { it.isNotBlank() } ?: defaultFileNameForMime(contentType, partId))
            .replace(Regex("[^a-zA-Z0-9._-]"), "_")
        val file = File(cacheDir, safeName)
        FileOutputStream(file).use { it.write(bytes) }

        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, contentType)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(intent)
        return true
    }

    fun saveMmsPartToDownloads(context: Context, partId: Long, contentType: String, fileName: String?): String? {
        val bytes = getMmsPartBytes(context, partId) ?: return null
        val safeName = (fileName?.takeIf { it.isNotBlank() } ?: defaultFileNameForMime(contentType, partId))
            .replace(Regex("[^a-zA-Z0-9._-]"), "_")

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, contentType)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            }
            val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return null
            context.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
            safeName
        } else {
            @Suppress("DEPRECATION")
            val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            downloadsDir.mkdirs()
            val outFile = File(downloadsDir, safeName)
            FileOutputStream(outFile).use { it.write(bytes) }
            outFile.absolutePath
        }
    }

    fun sendMms(
        context: Context,
        addresses: List<String>,
        body: String,
        attachmentPaths: List<String>,
        subscriptionId: Int?
    ): Long {
        val cleanRecipients = addresses.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        require(cleanRecipients.isNotEmpty()) { "At least one recipient required" }

        val parts = mutableListOf<MmsPduHelper.MmsPart>()
        if (body.isNotBlank()) {
            parts.add(
                MmsPduHelper.MmsPart(
                    contentType = "text/plain",
                    fileName = "text_0.txt",
                    charset = "UTF-8",
                    data = body.toByteArray(Charsets.UTF_8)
                )
            )
        }

        for ((idx, rawPath) in attachmentPaths.withIndex()) {
            val file = File(rawPath)
            if (!file.exists() || !file.isFile) continue
            val ext = file.extension.lowercase()
            val detectedMime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: "application/octet-stream"

            val (finalMime, finalBytes, finalName) = if (detectedMime.startsWith("image/")) {
                compressImageForIndiaMms(file, detectedMime, idx)
            } else {
                Triple(detectedMime, file.readBytes(), file.name)
            }

            parts.add(
                MmsPduHelper.MmsPart(
                    contentType = finalMime,
                    fileName = finalName,
                    charset = "UTF-8",
                    data = finalBytes
                )
            )
        }

        require(parts.isNotEmpty()) { "MMS must contain text or an attachment" }

        val threadId = Telephony.Threads.getOrCreateThreadId(context, cleanRecipients.toSet())
        val nowSec = System.currentTimeMillis() / 1000L

        val mmsId = insertMmsIntoProvider(
            context = context,
            uri = Telephony.Mms.Outbox.CONTENT_URI,
            threadId = threadId,
            messageBox = Telephony.Mms.MESSAGE_BOX_OUTBOX,
            messageType = MmsPduHelper.MESSAGE_TYPE_SEND_REQ,
            dateSeconds = nowSec,
            read = 1,
            from = null,
            toList = cleanRecipients,
            ccList = emptyList(),
            subject = null,
            contentType = "application/vnd.wap.multipart.mixed",
            parts = parts,
            subscriptionId = subscriptionId ?: -1
        )

        val pduBytes = MmsPduHelper.buildSendReq(cleanRecipients, null, parts)
        val outDir = File(context.cacheDir, "mms_out").apply { mkdirs() }
        val pduFile = File(outDir, "send_${System.currentTimeMillis()}_${mmsId}.pdu")
        FileOutputStream(pduFile).use { it.write(pduBytes) }

        val pduUri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", pduFile)
        grantMmsServicePermission(context, pduUri, Intent.FLAG_GRANT_READ_URI_PERMISSION)

        val mmsUri = if (mmsId > 0) {
            ContentUris.withAppendedId(Telephony.Mms.CONTENT_URI, mmsId)
        } else {
            null
        }

        val sentIntent = Intent(context, MmsSentReceiver::class.java).apply {
            action = ACTION_MMS_SENT
            putExtra("mms_uri", mmsUri?.toString() ?: "")
            putExtra("pdu_path", pduFile.absolutePath)
        }
        val reqCode = (mmsId.toInt().let { if (it > 0) it else System.currentTimeMillis().toInt() }) and 0x00FFFFFF
        val sentPending = PendingIntent.getBroadcast(
            context,
            reqCode,
            sentIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val smsManager = getSmsManager(context, subscriptionId)
        smsManager.sendMultimediaMessage(context, pduUri, null, null, sentPending)

        return if (mmsId > 0) -mmsId else 0L
    }

    fun downloadMms(
        context: Context,
        mmsId: Long,
        contentLocation: String,
        subscriptionId: Int?
    ) {
        val inDir = File(context.cacheDir, "mms_in").apply { mkdirs() }
        val dlFile = File(inDir, "dl_${System.currentTimeMillis()}_${mmsId}.pdu")
        val dlUri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", dlFile)
        grantMmsServicePermission(
            context,
            dlUri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        )

        val downloadedIntent = Intent(context, MmsDownloadedReceiver::class.java).apply {
            action = ACTION_MMS_DOWNLOADED
            putExtra("mms_id", mmsId)
            putExtra("pdu_path", dlFile.absolutePath)
            putExtra("sub_id", subscriptionId ?: -1)
        }
        val reqCode = (mmsId.toInt().let { if (it > 0) it else System.currentTimeMillis().toInt() }) and 0x00FFFFFF
        val pending = PendingIntent.getBroadcast(
            context,
            reqCode + 50000,
            downloadedIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val smsManager = getSmsManager(context, subscriptionId)
        smsManager.downloadMultimediaMessage(context, contentLocation, dlUri, null, pending)
    }

    fun retryMmsDownload(context: Context, negativeOrPositiveMmsId: Long): Boolean {
        val mmsId = kotlin.math.abs(negativeOrPositiveMmsId)
        var contentLocation: String? = null
        var subId: Int? = null
        context.contentResolver.query(
            ContentUris.withAppendedId(Telephony.Mms.CONTENT_URI, mmsId),
            arrayOf(Telephony.Mms.CONTENT_LOCATION, Telephony.Mms.SUBSCRIPTION_ID),
            null, null, null
        )?.use { c ->
            if (c.moveToFirst()) {
                val locIdx = c.getColumnIndex(Telephony.Mms.CONTENT_LOCATION)
                val subIdx = c.getColumnIndex(Telephony.Mms.SUBSCRIPTION_ID)
                if (locIdx >= 0) contentLocation = c.getString(locIdx)
                if (subIdx >= 0 && !c.isNull(subIdx)) {
                    val s = c.getInt(subIdx)
                    if (s >= 0) subId = s
                }
            }
        }
        if (contentLocation.isNullOrBlank()) return false
        downloadMms(context, mmsId, contentLocation!!, subId)
        return true
    }

    fun insertMmsIntoProvider(
        context: Context,
        uri: Uri,
        threadId: Long,
        messageBox: Int,
        messageType: Int,
        dateSeconds: Long,
        read: Int,
        from: String?,
        toList: List<String>,
        ccList: List<String>,
        subject: String?,
        contentType: String,
        parts: List<MmsPduHelper.MmsPart>,
        subscriptionId: Int,
        contentLocation: String? = null
    ): Long {
        val values = ContentValues().apply {
            put(Telephony.Mms.THREAD_ID, threadId)
            put(Telephony.Mms.MESSAGE_BOX, messageBox)
            put(Telephony.Mms.MESSAGE_TYPE, messageType)
            put(Telephony.Mms.DATE, dateSeconds)
            put(Telephony.Mms.READ, read)
            put(Telephony.Mms.SEEN, read)
            put(Telephony.Mms.MMS_VERSION, 18) // 1.2
            put(Telephony.Mms.CONTENT_TYPE, contentType)
            put(Telephony.Mms.TEXT_ONLY, if (parts.all { it.contentType.equals("text/plain", true) }) 1 else 0)
            if (!subject.isNullOrBlank()) put(Telephony.Mms.SUBJECT, subject)
            if (!contentLocation.isNullOrBlank()) put(Telephony.Mms.CONTENT_LOCATION, contentLocation)
            if (subscriptionId >= 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
                put(Telephony.Mms.SUBSCRIPTION_ID, subscriptionId)
            }
        }

        val inserted = try {
            context.contentResolver.insert(uri, values)
        } catch (e: Exception) {
            Log.e(TAG, "Failed inserting MMS into $uri: ${e.message}")
            null
        } ?: return -1L

        val mmsId = ContentUris.parseId(inserted)
        if (mmsId <= 0) return -1L

        // Insert addresses
        val addrUri = Uri.parse("content://mms/$mmsId/addr")
        if (!from.isNullOrBlank()) {
            insertAddr(context, addrUri, from, 137)
        }
        for (to in toList) {
            insertAddr(context, addrUri, to, 151)
        }
        for (cc in ccList) {
            insertAddr(context, addrUri, cc, 130)
        }

        // Insert parts
        val partUri = Uri.parse("content://mms/$mmsId/part")
        parts.forEachIndexed { index, part ->
            if (part.contentType.equals("application/smil", ignoreCase = true)) return@forEachIndexed
            val pv = ContentValues().apply {
                put(Telephony.Mms.Part.SEQ, index)
                put(Telephony.Mms.Part.CONTENT_TYPE, part.contentType)
                if (!part.fileName.isNullOrBlank()) {
                    put(Telephony.Mms.Part.NAME, part.fileName)
                    put(Telephony.Mms.Part.FILENAME, part.fileName)
                }
                if (part.contentType.equals("text/plain", ignoreCase = true)) {
                    put(Telephony.Mms.Part.CHARSET, 106)
                    put(Telephony.Mms.Part.TEXT, String(part.data, Charsets.UTF_8))
                }
            }
            val createdPartUri = context.contentResolver.insert(partUri, pv)
            if (createdPartUri != null && !part.contentType.equals("text/plain", ignoreCase = true) && part.data.isNotEmpty()) {
                try {
                    context.contentResolver.openOutputStream(createdPartUri)?.use { os ->
                        os.write(part.data)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed writing MMS part bytes: ${e.message}")
                }
            }
        }

        return mmsId
    }

    private fun insertAddr(context: Context, addrUri: Uri, address: String, type: Int) {
        val av = ContentValues().apply {
            put(Telephony.Mms.Addr.ADDRESS, address)
            put(Telephony.Mms.Addr.TYPE, type)
            put(Telephony.Mms.Addr.CHARSET, 106)
        }
        try {
            context.contentResolver.insert(addrUri, av)
        } catch (e: Exception) {
            Log.w(TAG, "Failed inserting MMS addr: ${e.message}")
        }
    }

    private fun compressImageForIndiaMms(
        file: File,
        mimeType: String,
        index: Int
    ): Triple<String, ByteArray, String> {
        val raw = file.readBytes()
        if (raw.size <= MAX_IMAGE_BYTES_INDIA && (mimeType == "image/jpeg" || mimeType == "image/png" || mimeType == "image/gif")) {
            return Triple(mimeType, raw, file.name)
        }

        // Decode bounds and downsample for carrier MMS limits
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, opts)
        var inSample = 1
        val maxDim = maxOf(opts.outWidth, opts.outHeight)
        while (maxDim / inSample > MAX_IMAGE_DIMENSION) {
            inSample *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = inSample }
        val bitmap = BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
            ?: return Triple(mimeType, raw, file.name)

        // Scale down precisely if still > MAX_IMAGE_DIMENSION
        val scaled = if (maxOf(bitmap.width, bitmap.height) > MAX_IMAGE_DIMENSION) {
            val ratio = MAX_IMAGE_DIMENSION.toFloat() / maxOf(bitmap.width, bitmap.height)
            val w = (bitmap.width * ratio).toInt().coerceAtLeast(1)
            val h = (bitmap.height * ratio).toInt().coerceAtLeast(1)
            Bitmap.createScaledBitmap(bitmap, w, h, true).also {
                if (it !== bitmap) bitmap.recycle()
            }
        } else {
            bitmap
        }

        var quality = 85
        var compressed: ByteArray
        do {
            val baos = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, quality, baos)
            compressed = baos.toByteArray()
            quality -= 15
        } while (compressed.size > MAX_IMAGE_BYTES_INDIA && quality >= 40)

        scaled.recycle()
        val outName = "${file.nameWithoutExtension.ifBlank { "image_$index" }}.jpg"
        return Triple("image/jpeg", compressed, outName)
    }

    private fun grantMmsServicePermission(context: Context, uri: Uri, flags: Int) {
        val packages = listOf("com.android.mms.service", "com.android.mms", "com.google.android.apps.messaging")
        for (pkg in packages) {
            try {
                context.grantUriPermission(pkg, uri, flags)
            } catch (_: Exception) {
            }
        }
    }

    private fun defaultFileNameForMime(ct: String, partId: Long): String {
        val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(ct.lowercase())
        return if (!ext.isNullOrBlank()) "mms_$partId.$ext" else "mms_$partId.bin"
    }
}
