package com.dheeru.sms_manager

import java.io.ByteArrayOutputStream
import java.nio.charset.Charset
import java.util.UUID

/**
 * Self-contained OMA-MMS-ENC PDU parser & builder for Android default-SMS MMS support.
 * Handles M-Notification.ind (0x82), M-Retrieve.conf (0x84), and M-Send.req (0x80).
 */
object MmsPduHelper {

    const val MESSAGE_TYPE_SEND_REQ = 0x80
    const val MESSAGE_TYPE_NOTIFICATION_IND = 0x82
    const val MESSAGE_TYPE_RETRIEVE_CONF = 0x84
    const val MESSAGE_TYPE_DELIVERY_IND = 0x86

    // MMS Header Field IDs (without high bit 0x80)
    private const val FIELD_BCC = 0x01
    private const val FIELD_CC = 0x02
    private const val FIELD_CONTENT_LOCATION = 0x03
    private const val FIELD_CONTENT_TYPE = 0x04
    private const val FIELD_DATE = 0x05
    private const val FIELD_DELIVERY_REPORT = 0x06
    private const val FIELD_DELIVERY_TIME = 0x07
    private const val FIELD_EXPIRY = 0x08
    private const val FIELD_FROM = 0x09
    private const val FIELD_MESSAGE_CLASS = 0x0A
    private const val FIELD_MESSAGE_ID = 0x0B
    private const val FIELD_MESSAGE_TYPE = 0x0C
    private const val FIELD_MMS_VERSION = 0x0D
    private const val FIELD_MESSAGE_SIZE = 0x0E
    private const val FIELD_PRIORITY = 0x0F
    private const val FIELD_READ_REPLY = 0x10
    private const val FIELD_REPORT_ALLOWED = 0x11
    private const val FIELD_RESPONSE_STATUS = 0x12
    private const val FIELD_RESPONSE_TEXT = 0x13
    private const val FIELD_SENDER_VISIBILITY = 0x14
    private const val FIELD_STATUS = 0x15
    private const val FIELD_SUBJECT = 0x16
    private const val FIELD_TO = 0x17
    private const val FIELD_TRANSACTION_ID = 0x18

    private val WELL_KNOWN_CONTENT_TYPES = arrayOf(
        "*/*",
        "text/*",
        "text/html",
        "text/plain",
        "text/x-hdml",
        "text/x-ttml",
        "text/x-vCalendar",
        "text/x-vCard",
        "text/vnd.wap.wml",
        "text/vnd.wap.wmlscript",
        "text/vnd.wap.wta-event",
        "multipart/*",
        "multipart/mixed",
        "multipart/form-data",
        "multipart/byteranges",
        "multipart/alternative",
        "application/*",
        "application/java-vm",
        "application/x-www-form-urlencoded",
        "application/x-hdmlc",
        "application/vnd.wap.wmlc",
        "application/vnd.wap.wmlscriptc",
        "application/vnd.wap.wta-eventc",
        "application/vnd.wap.uaprof",
        "application/vnd.wap.wtls-ca-certificate",
        "application/vnd.wap.wtls-user-certificate",
        "application/x-x509-ca-cert",
        "application/x-x509-user-cert",
        "image/*",
        "image/gif",
        "image/jpeg",
        "image/tiff",
        "image/png",
        "image/vnd.wap.wbmp",
        "application/vnd.wap.multipart.*",
        "application/vnd.wap.multipart.mixed",
        "application/vnd.wap.multipart.form-data",
        "application/vnd.wap.multipart.byteranges",
        "application/vnd.wap.multipart.alternative",
        "application/xml",
        "text/xml",
        "application/vnd.wap.wbxml",
        "application/x-x968-cross-cert",
        "application/x-x968-ca-cert",
        "application/x-x968-user-cert",
        "text/vnd.wap.si",
        "application/vnd.wap.sic",
        "text/vnd.wap.sl",
        "application/vnd.wap.slc",
        "text/vnd.wap.co",
        "application/vnd.wap.coc",
        "application/vnd.wap.multipart.related",
        "application/vnd.wap.sia",
        "text/vnd.wap.connectivity-xml",
        "application/vnd.wap.connectivity-wbxml",
        "application/pkcs7-mime",
        "application/vnd.wap.hashed-certificate",
        "application/vnd.wap.signed-certificate",
        "application/vnd.wap.cert-response",
        "application/xhtml+xml",
        "application/wml+xml",
        "text/css",
        "application/vnd.wap.mms-message",
        "application/vnd.wap.rollover-certificate",
        "application/vnd.wap.locc+wbxml",
        "application/vnd.wap.loc+xml",
        "application/vnd.syncml.dm+wbxml",
        "application/vnd.syncml.dm+xml",
        "application/vnd.syncml.notification",
        "application/vnd.wap.xhtml+xml",
        "application/vnd.wv.csp.cir",
        "application/vnd.oma.dd+xml",
        "application/vnd.oma.drm.message",
        "application/vnd.oma.drm.content",
        "application/vnd.oma.drm.rights+xml",
        "application/vnd.oma.drm.rights+wbxml"
    )

    data class MmsPart(
        val contentType: String,
        val fileName: String?,
        val charset: String,
        val data: ByteArray
    )

    data class ParsedMms(
        val messageType: Int = 0,
        val transactionId: String? = null,
        val contentLocation: String? = null,
        val from: String? = null,
        val to: List<String> = emptyList(),
        val cc: List<String> = emptyList(),
        val subject: String? = null,
        val dateSeconds: Long = System.currentTimeMillis() / 1000L,
        val messageSize: Long = 0L,
        val contentType: String = "application/vnd.wap.multipart.mixed",
        val parts: List<MmsPart> = emptyList()
    )

    class ByteReader(private val data: ByteArray) {
        var pos = 0

        fun hasRemaining(): Boolean = pos < data.size
        fun remaining(): Int = data.size - pos

        fun peek(): Int = if (pos < data.size) data[pos].toInt() and 0xFF else -1
        fun readByte(): Int = if (pos < data.size) data[pos++].toInt() and 0xFF else -1

        fun skip(count: Int) {
            pos = (pos + count).coerceAtMost(data.size)
        }

        fun readBytes(count: Int): ByteArray {
            val len = count.coerceIn(0, remaining())
            val out = data.copyOfRange(pos, pos + len)
            pos += len
            return out
        }

        fun readUintvar(): Int {
            var result = 0
            var count = 0
            while (hasRemaining() && count < 5) {
                val b = readByte()
                result = (result shl 7) or (b and 0x7F)
                count++
                if ((b and 0x80) == 0) break
            }
            return result
        }

        fun readValueLength(): Int {
            if (!hasRemaining()) return 0
            val b = readByte()
            return if (b < 31) b else if (b == 31) readUintvar() else 0
        }

        fun readLongInteger(): Long {
            val len = readByte()
            if (len <= 0 || len > 8) return 0L
            var value = 0L
            for (i in 0 until len) {
                if (!hasRemaining()) break
                value = (value shl 8) or readByte().toLong()
            }
            return value
        }

        fun readTextString(): String {
            if (!hasRemaining()) return ""
            if (peek() == 0x7F) readByte() // quote char
            val start = pos
            while (hasRemaining() && data[pos].toInt() != 0) {
                pos++
            }
            val str = String(data, start, pos - start, Charsets.UTF_8)
            if (hasRemaining() && data[pos].toInt() == 0) pos++
            return str
        }

        fun readEncodedString(): String {
            if (!hasRemaining()) return ""
            val first = peek()
            if (first < 32) {
                val len = readValueLength()
                val end = (pos + len).coerceAtMost(data.size)
                if (pos >= end) return ""
                val charsetCode = if ((data[pos].toInt() and 0x80) != 0) {
                    val code = readByte() and 0x7F
                    code
                } else {
                    readShortOrLongCharset()
                }
                val charset = charsetFromMib(charsetCode)
                val rawLen = (end - pos).coerceAtLeast(0)
                val bytes = readBytes(rawLen)
                val trimmed = if (bytes.isNotEmpty() && bytes.last().toInt() == 0) {
                    bytes.copyOfRange(0, bytes.size - 1)
                } else {
                    bytes
                }
                pos = end
                return String(trimmed, charset)
            }
            return readTextString()
        }

        private fun readShortOrLongCharset(): Int {
            if (!hasRemaining()) return 106 // UTF-8
            val b = peek()
            return if (b == 0) {
                readByte()
                106
            } else if (b < 31) {
                readLongInteger().toInt()
            } else {
                readTextString()
                106
            }
        }
    }

    private fun charsetFromMib(mib: Int): Charset {
        return when (mib) {
            3 -> Charsets.US_ASCII
            4 -> Charsets.ISO_8859_1
            106 -> Charsets.UTF_8
            1015 -> Charsets.UTF_16
            else -> Charsets.UTF_8
        }
    }

    private fun cleanMmsAddress(raw: String): String {
        val cleaned = raw
            .replace("/TYPE=PLMN", "", ignoreCase = true)
            .replace("/TYPE=IPv4", "", ignoreCase = true)
            .replace("/TYPE=IPv6", "", ignoreCase = true)
            .trim()
        return cleaned
    }

    /**
     * Format Indian / international phone numbers for MMS To header.
     */
    fun normalizeAddressForMms(address: String): String {
        val trimmed = address.trim()
        if (trimmed.contains("@")) return trimmed
        val digits = trimmed.filter { it.isDigit() || it == '+' }
        return "$digits/TYPE=PLMN"
    }

    fun parse(pdu: ByteArray): ParsedMms? {
        if (pdu.isEmpty()) return null
        val r = ByteReader(pdu)

        var messageType = 0
        var transactionId: String? = null
        var contentLocation: String? = null
        var from: String? = null
        val toList = mutableListOf<String>()
        val ccList = mutableListOf<String>()
        var subject: String? = null
        var dateSeconds = System.currentTimeMillis() / 1000L
        var messageSize = 0L
        var contentType = "application/vnd.wap.multipart.mixed"
        var hasContentType = false

        try {
            while (r.hasRemaining() && !hasContentType) {
                val rawField = r.readByte()
                if (rawField < 0x80) break
                val field = rawField and 0x7F

                when (field) {
                    FIELD_MESSAGE_TYPE -> {
                        messageType = r.readByte()
                    }
                    FIELD_TRANSACTION_ID, FIELD_MESSAGE_ID -> {
                        val s = r.readTextString()
                        if (field == FIELD_TRANSACTION_ID) transactionId = s
                    }
                    FIELD_MMS_VERSION -> {
                        r.readByte()
                    }
                    FIELD_DATE -> {
                        dateSeconds = r.readLongInteger()
                    }
                    FIELD_MESSAGE_SIZE -> {
                        messageSize = r.readLongInteger()
                    }
                    FIELD_EXPIRY, FIELD_DELIVERY_TIME -> {
                        val len = r.readValueLength()
                        r.skip(len)
                    }
                    FIELD_FROM -> {
                        val len = r.readValueLength()
                        val end = (r.pos + len).coerceAtMost(pdu.size)
                        if (r.pos < end) {
                            val token = r.readByte()
                            if (token == 0x80 && r.pos < end) {
                                from = cleanMmsAddress(r.readEncodedString())
                            }
                        }
                        r.pos = end
                    }
                    FIELD_TO -> {
                        val addr = cleanMmsAddress(r.readEncodedString())
                        if (addr.isNotEmpty() && addr != "insert-address-token") {
                            toList.add(addr)
                        }
                    }
                    FIELD_CC -> {
                        val addr = cleanMmsAddress(r.readEncodedString())
                        if (addr.isNotEmpty() && addr != "insert-address-token") {
                            ccList.add(addr)
                        }
                    }
                    FIELD_BCC -> {
                        r.readEncodedString()
                    }
                    FIELD_SUBJECT -> {
                        subject = r.readEncodedString()
                    }
                    FIELD_RESPONSE_TEXT -> {
                        r.readEncodedString()
                    }
                    FIELD_CONTENT_LOCATION -> {
                        contentLocation = r.readTextString()
                    }
                    FIELD_MESSAGE_CLASS -> {
                        val p = r.peek()
                        if (p >= 0x80) r.readByte() else r.readTextString()
                    }
                    FIELD_DELIVERY_REPORT, FIELD_READ_REPLY, FIELD_REPORT_ALLOWED,
                    FIELD_SENDER_VISIBILITY, FIELD_PRIORITY, FIELD_STATUS, FIELD_RESPONSE_STATUS -> {
                        r.readByte()
                    }
                    FIELD_CONTENT_TYPE -> {
                        contentType = readContentType(r).first
                        hasContentType = true
                    }
                    else -> {
                        // Unknown header: try skipping safely
                        val p = r.peek()
                        when {
                            p >= 0x80 -> r.readByte()
                            p in 0..31 -> {
                                val len = r.readValueLength()
                                r.skip(len)
                            }
                            else -> r.readTextString()
                        }
                    }
                }
            }

            val parts = if (hasContentType && contentType.contains("multipart", ignoreCase = true) && r.hasRemaining()) {
                parseMultipart(r)
            } else {
                emptyList()
            }

            return ParsedMms(
                messageType = messageType,
                transactionId = transactionId,
                contentLocation = contentLocation,
                from = from,
                to = toList,
                cc = ccList,
                subject = subject,
                dateSeconds = dateSeconds,
                messageSize = messageSize,
                contentType = contentType,
                parts = parts
            )
        } catch (_: Exception) {
            return ParsedMms(
                messageType = messageType,
                transactionId = transactionId,
                contentLocation = contentLocation,
                from = from,
                to = toList,
                cc = ccList,
                subject = subject,
                dateSeconds = dateSeconds,
                messageSize = messageSize,
                contentType = contentType
            )
        }
    }

    private fun readContentType(r: ByteReader): Pair<String, Map<String, String>> {
        val params = mutableMapOf<String, String>()
        if (!r.hasRemaining()) return "application/octet-stream" to params
        val first = r.peek()
        if (first >= 0x80) {
            val idx = r.readByte() and 0x7F
            val ct = WELL_KNOWN_CONTENT_TYPES.getOrElse(idx) { "application/octet-stream" }
            return ct to params
        }
        if (first >= 32) {
            return r.readTextString() to params
        }

        // General form: Value-length Media-type Parameters
        val len = r.readValueLength()
        val end = (r.pos + len).coerceAtMost(r.pos + r.remaining())
        if (r.pos >= end) return "application/octet-stream" to params

        val mediaNext = r.peek()
        val ct = if (mediaNext >= 0x80) {
            val idx = r.readByte() and 0x7F
            WELL_KNOWN_CONTENT_TYPES.getOrElse(idx) { "application/octet-stream" }
        } else {
            r.readTextString()
        }

        while (r.pos < end) {
            val paramCode = r.peek()
            if (paramCode >= 0x80) {
                val pId = r.readByte() and 0x7F
                when (pId) {
                    0x01 -> { // Charset
                        val cs = if (r.peek() >= 0x80) (r.readByte() and 0x7F) else r.readLongInteger().toInt()
                        params["charset"] = charsetFromMib(cs).name()
                    }
                    0x02, 0x05 -> { // Name / Filename
                        params["name"] = r.readTextString()
                    }
                    0x09 -> { // Type
                        val typeVal = if (r.peek() >= 0x80) {
                            WELL_KNOWN_CONTENT_TYPES.getOrElse(r.readByte() and 0x7F) { "" }
                        } else {
                            r.readTextString()
                        }
                        if (typeVal.isNotEmpty()) params["type"] = typeVal
                    }
                    0x0A -> { // Start
                        params["start"] = r.readTextString()
                    }
                    else -> {
                        if (r.peek() >= 0x80) r.readByte() else r.readTextString()
                    }
                }
            } else if (paramCode in 1..31) {
                r.pos = end
            } else {
                val key = r.readTextString()
                val value = if (r.pos < end) r.readTextString() else ""
                if (key.isNotEmpty()) params[key.lowercase()] = value
            }
        }
        r.pos = end
        return ct to params
    }

    private fun parseMultipart(r: ByteReader): List<MmsPart> {
        val parts = mutableListOf<MmsPart>()
        val count = r.readUintvar().coerceIn(0, 64)
        for (i in 0 until count) {
            if (!r.hasRemaining()) break
            val headersLen = r.readUintvar()
            val dataLen = r.readUintvar()
            val headerEnd = (r.pos + headersLen).coerceAtMost(r.pos + r.remaining())

            val (ct, ctParams) = readContentType(r)
            var fileName = ctParams["name"]
            val charset = ctParams["charset"] ?: "UTF-8"

            while (r.pos < headerEnd) {
                val b = r.peek()
                if (b >= 0x80) {
                    val hdr = r.readByte() and 0x7F
                    when (hdr) {
                        0x0E -> { // Content-Location
                            val loc = r.readTextString()
                            if (fileName.isNullOrEmpty()) fileName = loc
                        }
                        0x40 -> { // Content-ID
                            val cid = r.readTextString()
                            if (fileName.isNullOrEmpty()) fileName = cid.trim('<', '>')
                        }
                        0x2E -> { // Content-Disposition
                            val len = r.readValueLength()
                            val dispEnd = (r.pos + len).coerceAtMost(headerEnd)
                            r.pos = dispEnd
                        }
                        else -> {
                            val next = r.peek()
                            when {
                                next >= 0x80 -> r.readByte()
                                next in 0..31 -> {
                                    val len = r.readValueLength()
                                    r.skip(len)
                                }
                                else -> r.readTextString()
                            }
                        }
                    }
                } else {
                    val name = r.readTextString()
                    if (r.pos < headerEnd) {
                        val value = r.readTextString()
                        if (name.equals("name", true) || name.equals("filename", true)) {
                            fileName = value
                        }
                    }
                }
            }
            r.pos = headerEnd
            val payload = r.readBytes(dataLen)
            parts.add(MmsPart(ct, fileName, charset, payload))
        }
        return parts
    }

    /**
     * Builds an OMA-MMS M-Send.req PDU ready for SmsManager.sendMultimediaMessage.
     */
    fun buildSendReq(
        recipients: List<String>,
        subject: String?,
        parts: List<MmsPart>
    ): ByteArray {
        val out = ByteArrayOutputStream()

        // X-Mms-Message-Type: m-send-req (0x80)
        out.write(0x8C)
        out.write(MESSAGE_TYPE_SEND_REQ)

        // X-Mms-Transaction-Id
        val txId = "T${UUID.randomUUID().toString().take(16)}"
        out.write(0x98)
        out.write(txId.toByteArray(Charsets.US_ASCII))
        out.write(0x00)

        // X-Mms-MMS-Version: 1.2 (0x92)
        out.write(0x8D)
        out.write(0x92)

        // Date (long integer in seconds)
        val nowSec = System.currentTimeMillis() / 1000L
        out.write(0x85)
        writeLongInteger(out, nowSec)

        // From: insert-address-token (0x01, 0x81)
        out.write(0x89)
        out.write(0x01)
        out.write(0x81)

        // To: one header per recipient
        for (addr in recipients) {
            val norm = normalizeAddressForMms(addr)
            out.write(0x97)
            writeEncodedString(out, norm)
        }

        // Optional Subject
        if (!subject.isNullOrBlank()) {
            out.write(0x96)
            writeEncodedString(out, subject)
        }

        // X-Mms-Message-Class: Personal (0x80)
        out.write(0x8A)
        out.write(0x80)

        // X-Mms-Priority: Normal (0x81)
        out.write(0x8F)
        out.write(0x81)

        // Content-Type: application/vnd.wap.multipart.mixed (0x23 | 0x80 = 0xA3)
        out.write(0x84)
        out.write(0xA3)

        // Multipart body
        writeUintvar(out, parts.size)
        for (part in parts) {
            val headerBytes = ByteArrayOutputStream()
            writePartContentType(headerBytes, part.contentType, part.fileName)
            if (!part.fileName.isNullOrBlank()) {
                headerBytes.write(0x8E) // Content-Location
                headerBytes.write(part.fileName.toByteArray(Charsets.UTF_8))
                headerBytes.write(0x00)
            }
            val hdr = headerBytes.toByteArray()
            writeUintvar(out, hdr.size)
            writeUintvar(out, part.data.size)
            out.write(hdr)
            out.write(part.data)
        }

        return out.toByteArray()
    }

    private fun writePartContentType(out: ByteArrayOutputStream, contentType: String, fileName: String?) {
        val wellKnownIdx = WELL_KNOWN_CONTENT_TYPES.indexOfFirst { it.equals(contentType, ignoreCase = true) }
        val isPlainText = contentType.equals("text/plain", ignoreCase = true)

        if (wellKnownIdx >= 0 && !isPlainText && fileName.isNullOrBlank()) {
            out.write(wellKnownIdx or 0x80)
            return
        }

        val ctStream = ByteArrayOutputStream()
        if (wellKnownIdx >= 0) {
            ctStream.write(wellKnownIdx or 0x80)
        } else {
            ctStream.write(contentType.toByteArray(Charsets.US_ASCII))
            ctStream.write(0x00)
        }

        if (isPlainText) {
            // Charset param (0x81) = UTF-8 (106 -> 0x6A | 0x80 = 0xEA)
            ctStream.write(0x81)
            ctStream.write(0xEA)
        }
        if (!fileName.isNullOrBlank()) {
            ctStream.write(0x82) // Name
            ctStream.write(fileName.toByteArray(Charsets.UTF_8))
            ctStream.write(0x00)
        }

        val ctBytes = ctStream.toByteArray()
        writeValueLength(out, ctBytes.size)
        out.write(ctBytes)
    }

    private fun writeValueLength(out: ByteArrayOutputStream, len: Int) {
        if (len < 31) {
            out.write(len)
        } else {
            out.write(31)
            writeUintvar(out, len)
        }
    }

    private fun writeUintvar(out: ByteArrayOutputStream, value: Int) {
        var v = value
        val buf = ByteArray(5)
        var i = 4
        buf[i] = (v and 0x7F).toByte()
        v = v ushr 7
        while (v > 0 && i > 0) {
            i--
            buf[i] = ((v and 0x7F) or 0x80).toByte()
            v = v ushr 7
        }
        out.write(buf, i, 5 - i)
    }

    private fun writeLongInteger(out: ByteArrayOutputStream, value: Long) {
        val bytes = mutableListOf<Int>()
        var v = value
        do {
            bytes.add(0, (v and 0xFF).toInt())
            v = v ushr 8
        } while (v > 0)
        out.write(bytes.size)
        for (b in bytes) out.write(b)
    }

    private fun writeEncodedString(out: ByteArrayOutputStream, text: String) {
        val textBytes = text.toByteArray(Charsets.UTF_8)
        val totalLen = 1 + textBytes.size + 1 // charset + text + NUL
        writeValueLength(out, totalLen)
        out.write(0xEA) // UTF-8 MIBenum 106 | 0x80
        out.write(textBytes)
        out.write(0x00)
    }
}
