package com.dheeru.sms_manager

import android.content.Context
import android.net.Uri
import android.provider.ContactsContract
import android.provider.Telephony
import android.util.Log

object SmsFetcher {
    private const val TAG = "SmsFetcher"

    /**
     * Fetches thread summaries using a SINGLE pass through content://sms.
     *
     * Strategy: query all SMS sorted by date DESC, iterate in Kotlin to collect
     * the first (latest) message per thread_id. This is O(messages until we have
     * `limit` unique threads) — far faster than N+2 queries per thread.
     *
     * After collecting thread data, we do ONE batch contact lookup for all
     * unique addresses, entirely on the native side (no MethodChannel round trips).
     */
    fun fetchThreads(context: Context, limit: Int, offset: Int): List<Map<String, Any?>> {
        // ── Step 1: Single pass through SMS to collect latest msg per thread ──
        val threadOrder = mutableListOf<Long>()           // insertion-ordered thread IDs
        val threadData  = mutableMapOf<Long, MutableMap<String, Any?>>()

        val smsCursor = context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(
                Telephony.Sms._ID,
                Telephony.Sms.THREAD_ID,
                Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY,
                Telephony.Sms.DATE,
                Telephony.Sms.READ,
                Telephony.Sms.TYPE
            ),
            null, null,
            "${Telephony.Sms.DATE} DESC"
        )

        smsCursor?.use { c ->
            val idIdx       = c.getColumnIndexOrThrow(Telephony.Sms._ID)
            val threadIdIdx = c.getColumnIndexOrThrow(Telephony.Sms.THREAD_ID)
            val addressIdx  = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val bodyIdx     = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val dateIdx     = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            val readIdx     = c.getColumnIndexOrThrow(Telephony.Sms.READ)
            val typeIdx     = c.getColumnIndexOrThrow(Telephony.Sms.TYPE)

            Log.d(TAG, "SMS cursor has ${c.count} total rows")

            while (c.moveToNext()) {
                val tid = c.getLong(threadIdIdx)

                if (tid !in threadData) {
                    val rawBody = c.getString(bodyIdx) ?: ""
                    val isDraft = c.getInt(typeIdx) == Telephony.Sms.MESSAGE_TYPE_DRAFT
                    val snippet = if (isDraft) "[Draft] $rawBody" else rawBody
                    
                    threadOrder.add(tid)
                    threadData[tid] = mutableMapOf(
                        "id"           to tid,
                        "recipientIds" to "",
                        "address"      to (c.getString(addressIdx) ?: ""),
                        "snippet"      to snippet,
                        "date"         to c.getLong(dateIdx),
                        "read"         to c.getInt(readIdx),  // 0=unread for this msg
                        "messageCount" to 1,
                        "hasUnread"    to (c.getInt(readIdx) == 0),
                        "unreadCount"  to if (c.getInt(readIdx) == 0) 1 else 0
                    )
                } else {
                    // Track unread: if ANY message in this thread is unread, mark thread unread
                    if (c.getInt(readIdx) == 0) {
                        threadData[tid]!!["hasUnread"] = true
                        threadData[tid]!!["unreadCount"] = (threadData[tid]!!["unreadCount"] as Int) + 1
                    }
                    threadData[tid]!!["messageCount"] = (threadData[tid]!!["messageCount"] as Int) + 1
                }
            }
        } ?: Log.e(TAG, "SMS content resolver returned null")

        // ── Step 1b: Merge MMS rows into thread summaries ──
        mergeMmsIntoThreads(context, threadOrder, threadData, selection = "${Telephony.Mms.MESSAGE_BOX} != ?", selectionArgs = arrayOf(Telephony.Mms.MESSAGE_BOX_DRAFTS.toString()))

        // Sort threads newest-first across both SMS and MMS
        threadOrder.sortByDescending { threadData[it]!!["date"] as Long }

        // ── Step 2: Apply offset/limit ──
        val pagedThreadIds = threadOrder.drop(offset).take(limit)
        Log.d(TAG, "fetchThreads: ${threadOrder.size} unique threads found, returning ${pagedThreadIds.size}")

        // ── Step 3: Finalize read status (use hasUnread flag) ──
        pagedThreadIds.forEach { tid ->
            val data = threadData[tid]!!
            data["read"] = if (data["hasUnread"] as Boolean) 0 else 1
            data.remove("hasUnread")
        }

        // ── Step 4: Batch contact lookup for all unique addresses ──
        val addresses = pagedThreadIds
            .mapNotNull { tid -> threadData[tid]!!["address"] as? String }
            .filter { it.isNotEmpty() }
            .distinct()

        val contactMap = batchLookupContacts(context, addresses)
        Log.d(TAG, "Contact lookup: ${contactMap.size}/${addresses.size} resolved")

        // ── Step 5: Assemble final result ──
        return pagedThreadIds.map { tid ->
            val data    = threadData[tid]!!
            val address = data["address"] as? String ?: ""
            val contact = contactMap[address]
            data["contactName"]     = contact?.get("name")
            data["contactPhotoUri"] = contact?.get("photoUri")
            data
        }
    }

    /**
     * Delta sync: fetches full thread summaries for threads that have new activity since a given timestamp.
     * Finds updated thread IDs via DATE > timestamp, then aggregates all messages for those threads
     * so messageCount, unreadCount, and read state remain accurate.
     */
    fun fetchThreadsSince(context: Context, timestamp: Long, limit: Int = 10000): List<Map<String, Any?>> {
        val updatedThreadIds = LinkedHashSet<Long>()

        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms.THREAD_ID),
            "${Telephony.Sms.DATE} > ?",
            arrayOf(timestamp.toString()),
            "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            val threadIdIdx = c.getColumnIndexOrThrow(Telephony.Sms.THREAD_ID)
            while (c.moveToNext() && updatedThreadIds.size < limit) {
                updatedThreadIds.add(c.getLong(threadIdIdx))
            }
        } ?: Log.e(TAG, "SMS content resolver returned null for fetchThreadsSince")

        // Also check MMS activity since timestamp (MMS DATE is in seconds)
        val tsSeconds = timestamp / 1000L
        context.contentResolver.query(
            Telephony.Mms.CONTENT_URI,
            arrayOf(Telephony.Mms.THREAD_ID),
            "${Telephony.Mms.DATE} > ?",
            arrayOf(tsSeconds.toString()),
            "${Telephony.Mms.DATE} DESC"
        )?.use { c ->
            val threadIdIdx = c.getColumnIndex(Telephony.Mms.THREAD_ID)
            if (threadIdIdx >= 0) {
                while (c.moveToNext() && updatedThreadIds.size < limit) {
                    val tid = c.getLong(threadIdIdx)
                    if (tid > 0) updatedThreadIds.add(tid)
                }
            }
        }

        if (updatedThreadIds.isEmpty()) return emptyList()
        return fetchThreadsByIds(context, updatedThreadIds.toList()).take(limit)
    }

    /**
     * Fetches the current summary for a single thread (or null if the thread has no messages left).
     */
    fun fetchThreadById(context: Context, threadId: Long): Map<String, Any?>? {
        return fetchThreadsByIds(context, listOf(threadId)).firstOrNull()
    }

    private fun fetchThreadsByIds(context: Context, threadIds: List<Long>): List<Map<String, Any?>> {
        if (threadIds.isEmpty()) return emptyList()
        val threadOrder = mutableListOf<Long>()
        val threadData = mutableMapOf<Long, MutableMap<String, Any?>>()

        // Query in chunks of 500 thread IDs to stay well below SQLite bind-parameter limits (999)
        for (chunk in threadIds.chunked(500)) {
            val placeholders = chunk.joinToString(",") { "?" }
            val args = chunk.map { it.toString() }.toTypedArray()

            context.contentResolver.query(
                Telephony.Sms.CONTENT_URI,
                arrayOf(
                    Telephony.Sms._ID,
                    Telephony.Sms.THREAD_ID,
                    Telephony.Sms.ADDRESS,
                    Telephony.Sms.BODY,
                    Telephony.Sms.DATE,
                    Telephony.Sms.READ,
                    Telephony.Sms.TYPE
                ),
                "${Telephony.Sms.THREAD_ID} IN ($placeholders)",
                args,
                "${Telephony.Sms.DATE} DESC"
            )?.use { c ->
                val threadIdIdx = c.getColumnIndexOrThrow(Telephony.Sms.THREAD_ID)
                val addressIdx  = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
                val bodyIdx     = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
                val dateIdx     = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
                val readIdx     = c.getColumnIndexOrThrow(Telephony.Sms.READ)
                val typeIdx     = c.getColumnIndexOrThrow(Telephony.Sms.TYPE)

                while (c.moveToNext()) {
                    val tid = c.getLong(threadIdIdx)
                    if (tid !in threadData) {
                        val rawBody = c.getString(bodyIdx) ?: ""
                        val isDraft = c.getInt(typeIdx) == Telephony.Sms.MESSAGE_TYPE_DRAFT
                        val snippet = if (isDraft) "[Draft] $rawBody" else rawBody

                        threadOrder.add(tid)
                        threadData[tid] = mutableMapOf(
                            "id"           to tid,
                            "recipientIds" to "",
                            "address"      to (c.getString(addressIdx) ?: ""),
                            "snippet"      to snippet,
                            "date"         to c.getLong(dateIdx),
                            "read"         to c.getInt(readIdx),
                            "messageCount" to 1,
                            "hasUnread"    to (c.getInt(readIdx) == 0),
                            "unreadCount"  to if (c.getInt(readIdx) == 0) 1 else 0
                        )
                    } else {
                        if (c.getInt(readIdx) == 0) {
                            threadData[tid]!!["hasUnread"] = true
                            threadData[tid]!!["unreadCount"] = (threadData[tid]!!["unreadCount"] as Int) + 1
                        }
                        threadData[tid]!!["messageCount"] = (threadData[tid]!!["messageCount"] as Int) + 1
                    }
                }
            }

            mergeMmsIntoThreads(
                context,
                threadOrder,
                threadData,
                selection = "${Telephony.Mms.THREAD_ID} IN ($placeholders) AND ${Telephony.Mms.MESSAGE_BOX} != ?",
                selectionArgs = args + Telephony.Mms.MESSAGE_BOX_DRAFTS.toString()
            )
        }

        // Finalize read status and sort newest first
        threadOrder.sortByDescending { threadData[it]!!["date"] as Long }
        threadOrder.forEach { tid ->
            val data = threadData[tid]!!
            data["read"] = if (data["hasUnread"] as Boolean) 0 else 1
            data.remove("hasUnread")
        }

        // Batch contact lookup
        val addresses = threadOrder
            .mapNotNull { tid -> threadData[tid]!!["address"] as? String }
            .filter { it.isNotEmpty() }
            .distinct()

        val contactMap = batchLookupContacts(context, addresses)

        return threadOrder.map { tid ->
            val data    = threadData[tid]!!
            val address = data["address"] as? String ?: ""
            val contact = contactMap[address]
            data["contactName"]     = contact?.get("name")
            data["contactPhotoUri"] = contact?.get("photoUri")
            data
        }
    }

    /**
     * Batch-resolves phone numbers → contact info using ContactsContract.
     * All lookups happen here in Kotlin — zero MethodChannel round trips per contact.
     */
    fun batchLookupContacts(context: Context, addresses: List<String>): Map<String, Map<String, String?>> {
        val result = mutableMapOf<String, Map<String, String?>>()
        for (address in addresses) {
            try {
                val uri = Uri.withAppendedPath(
                    ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
                    Uri.encode(address)
                )
                context.contentResolver.query(
                    uri,
                    arrayOf(
                        ContactsContract.PhoneLookup.DISPLAY_NAME,
                        ContactsContract.PhoneLookup.PHOTO_URI
                    ),
                    null, null, null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        result[address] = mapOf(
                            "name"     to c.getString(0),
                            "photoUri" to c.getString(1)
                        )
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Contact lookup failed for $address: ${e.message}")
            }
        }
        return result
    }

    /**
     * Fetches messages (both SMS and MMS) for a single thread (or all threads if threadId == null).
     * Merges SMS + MMS chronologically descending and slices [offset, offset + limit).
     */
    fun fetchMessages(context: Context, threadId: Long?, limit: Int, offset: Int): List<Map<String, Any?>> {
        val needed = offset + limit
        val messages = mutableListOf<Map<String, Any?>>()
        val selection = if (threadId != null) "${Telephony.Sms.THREAD_ID} = ? AND ${Telephony.Sms.TYPE} != ?" else "${Telephony.Sms.TYPE} != ?"
        val selectionArgs = if (threadId != null) arrayOf(threadId.toString(), Telephony.Sms.MESSAGE_TYPE_DRAFT.toString()) else arrayOf(Telephony.Sms.MESSAGE_TYPE_DRAFT.toString())

        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(
                Telephony.Sms._ID,
                Telephony.Sms.THREAD_ID,
                Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY,
                Telephony.Sms.DATE,
                Telephony.Sms.READ,
                Telephony.Sms.TYPE,
                Telephony.Sms.SUBSCRIPTION_ID,
                Telephony.Sms.STATUS
            ),
            selection,
            selectionArgs,
            "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            Log.d(TAG, "fetchMessages(thread=$threadId): ${c.count} SMS rows available")

            val idIdx       = c.getColumnIndexOrThrow(Telephony.Sms._ID)
            val threadIdIdx = c.getColumnIndexOrThrow(Telephony.Sms.THREAD_ID)
            val addressIdx  = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val bodyIdx     = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val dateIdx     = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            val readIdx     = c.getColumnIndexOrThrow(Telephony.Sms.READ)
            val typeIdx     = c.getColumnIndexOrThrow(Telephony.Sms.TYPE)
            val subIdIdx    = c.getColumnIndex(Telephony.Sms.SUBSCRIPTION_ID)
            val statusIdx   = c.getColumnIndex(Telephony.Sms.STATUS)

            var count = 0
            while (c.moveToNext() && count < needed) {
                val subId = if (subIdIdx >= 0 && !c.isNull(subIdIdx)) c.getInt(subIdIdx) else -1
                val status = if (statusIdx >= 0 && !c.isNull(statusIdx)) c.getInt(statusIdx) else -1
                messages.add(mapOf(
                    "id"             to c.getLong(idIdx),
                    "threadId"       to c.getLong(threadIdIdx),
                    "address"        to c.getString(addressIdx),
                    "body"           to c.getString(bodyIdx),
                    "date"           to c.getLong(dateIdx),
                    "read"           to c.getInt(readIdx),
                    "type"           to c.getInt(typeIdx),
                    "subscriptionId" to subId,
                    "status"         to status,
                    "isMms"          to 0
                ))
                count++
            }
        } ?: Log.e(TAG, "SMS content resolver returned null for fetchMessages")

        // Also fetch MMS messages for this thread (or all threads)
        val mmsSelection = if (threadId != null) {
            "${Telephony.Mms.THREAD_ID} = ? AND ${Telephony.Mms.MESSAGE_BOX} != ?"
        } else {
            "${Telephony.Mms.MESSAGE_BOX} != ?"
        }
        val mmsSelectionArgs = if (threadId != null) {
            arrayOf(threadId.toString(), Telephony.Mms.MESSAGE_BOX_DRAFTS.toString())
        } else {
            arrayOf(Telephony.Mms.MESSAGE_BOX_DRAFTS.toString())
        }

        try {
            context.contentResolver.query(
                Telephony.Mms.CONTENT_URI,
                arrayOf(
                    Telephony.Mms._ID,
                    Telephony.Mms.THREAD_ID,
                    Telephony.Mms.DATE,
                    Telephony.Mms.READ,
                    Telephony.Mms.MESSAGE_BOX,
                    Telephony.Mms.MESSAGE_TYPE,
                    Telephony.Mms.SUBJECT,
                    Telephony.Mms.SUBSCRIPTION_ID,
                    Telephony.Mms.STATUS
                ),
                mmsSelection,
                mmsSelectionArgs,
                "${Telephony.Mms.DATE} DESC"
            )?.use { c ->
                val idIdx = c.getColumnIndexOrThrow(Telephony.Mms._ID)
                val tidIdx = c.getColumnIndex(Telephony.Mms.THREAD_ID)
                val dateIdx = c.getColumnIndexOrThrow(Telephony.Mms.DATE)
                val readIdx = c.getColumnIndexOrThrow(Telephony.Mms.READ)
                val boxIdx = c.getColumnIndexOrThrow(Telephony.Mms.MESSAGE_BOX)
                val mTypeIdx = c.getColumnIndex(Telephony.Mms.MESSAGE_TYPE)
                val subIdx = c.getColumnIndex(Telephony.Mms.SUBJECT)
                val subIdIdx = c.getColumnIndex(Telephony.Mms.SUBSCRIPTION_ID)
                val statusIdx = c.getColumnIndex(Telephony.Mms.STATUS)

                var count = 0
                while (c.moveToNext() && count < needed) {
                    val mmsId = c.getLong(idIdx)
                    val tid = if (tidIdx >= 0) c.getLong(tidIdx) else -1L
                    val dateMs = c.getLong(dateIdx) * 1000L
                    val read = c.getInt(readIdx)
                    val box = c.getInt(boxIdx)
                    val mType = if (mTypeIdx >= 0 && !c.isNull(mTypeIdx)) c.getInt(mTypeIdx) else 0
                    val subject = if (subIdx >= 0) c.getString(subIdx) else null
                    val subId = if (subIdIdx >= 0 && !c.isNull(subIdIdx)) c.getInt(subIdIdx) else -1
                    val status = if (statusIdx >= 0 && !c.isNull(statusIdx)) c.getInt(statusIdx) else -1

                    val details = MmsHelper.readMmsDetails(context, mmsId)
                    val peerAddr = when {
                        box == Telephony.Mms.MESSAGE_BOX_INBOX ->
                            details.from ?: details.recipients.firstOrNull() ?: ""
                        details.recipients.size > 1 ->
                            details.recipients.joinToString(", ")
                        else ->
                            details.recipients.firstOrNull() ?: details.from ?: ""
                    }
                    val typeMapped = when (box) {
                        Telephony.Mms.MESSAGE_BOX_INBOX -> 1
                        Telephony.Mms.MESSAGE_BOX_SENT -> 2
                        Telephony.Mms.MESSAGE_BOX_DRAFTS -> 3
                        Telephony.Mms.MESSAGE_BOX_OUTBOX -> 4
                        Telephony.Mms.MESSAGE_BOX_FAILED -> 5
                        else -> 1
                    }

                    messages.add(
                        mapOf(
                            "id" to -mmsId, // Negative ID prevents primary-key collision with SMS _id
                            "threadId" to tid,
                            "address" to peerAddr,
                            "body" to details.textBody,
                            "date" to dateMs,
                            "read" to read,
                            "type" to typeMapped,
                            "subscriptionId" to subId,
                            "status" to status,
                            "isMms" to 1,
                            "subject" to subject,
                            "mmsMessageType" to mType,
                            "attachments" to details.attachments
                        )
                    )
                    count++
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "MMS fetchMessages error: ${e.message}")
        }

        messages.sortByDescending { it["date"] as Long }
        return messages.drop(offset).take(limit)
    }

    private fun mergeMmsIntoThreads(
        context: Context,
        threadOrder: MutableList<Long>,
        threadData: MutableMap<Long, MutableMap<String, Any?>>,
        selection: String?,
        selectionArgs: Array<String>?
    ) {
        try {
            context.contentResolver.query(
                Telephony.Mms.CONTENT_URI,
                arrayOf(
                    Telephony.Mms._ID,
                    Telephony.Mms.THREAD_ID,
                    Telephony.Mms.DATE,
                    Telephony.Mms.READ,
                    Telephony.Mms.MESSAGE_BOX,
                    Telephony.Mms.MESSAGE_TYPE,
                    Telephony.Mms.SUBJECT
                ),
                selection,
                selectionArgs,
                "${Telephony.Mms.DATE} DESC"
            )?.use { c ->
                val idIdx = c.getColumnIndexOrThrow(Telephony.Mms._ID)
                val tidIdx = c.getColumnIndex(Telephony.Mms.THREAD_ID)
                val dateIdx = c.getColumnIndexOrThrow(Telephony.Mms.DATE)
                val readIdx = c.getColumnIndexOrThrow(Telephony.Mms.READ)
                val boxIdx = c.getColumnIndexOrThrow(Telephony.Mms.MESSAGE_BOX)
                val mTypeIdx = c.getColumnIndex(Telephony.Mms.MESSAGE_TYPE)
                val subIdx = c.getColumnIndex(Telephony.Mms.SUBJECT)

                while (c.moveToNext()) {
                    val mmsId = c.getLong(idIdx)
                    val tid = if (tidIdx >= 0) c.getLong(tidIdx) else -1L
                    if (tid <= 0) continue

                    val dateMs = c.getLong(dateIdx) * 1000L
                    val read = c.getInt(readIdx)
                    val box = c.getInt(boxIdx)
                    val mType = if (mTypeIdx >= 0 && !c.isNull(mTypeIdx)) c.getInt(mTypeIdx) else 0
                    val subject = if (subIdx >= 0) c.getString(subIdx) else null

                    val existing = threadData[tid]
                    if (existing == null) {
                        val details = MmsHelper.readMmsDetails(context, mmsId)
                        val snippet = MmsHelper.snippetForMms(subject, details, mType)
                        val addr = when {
                            box == Telephony.Mms.MESSAGE_BOX_INBOX ->
                                details.from ?: details.recipients.firstOrNull() ?: ""
                            details.recipients.size > 1 ->
                                details.recipients.joinToString(", ")
                            else ->
                                details.recipients.firstOrNull() ?: details.from ?: ""
                        }
                        threadOrder.add(tid)
                        threadData[tid] = mutableMapOf(
                            "id" to tid,
                            "recipientIds" to "",
                            "address" to addr,
                            "snippet" to snippet,
                            "date" to dateMs,
                            "read" to read,
                            "messageCount" to 1,
                            "hasUnread" to (read == 0),
                            "unreadCount" to if (read == 0) 1 else 0
                        )
                    } else {
                        val existingDate = existing["date"] as Long
                        if (dateMs > existingDate) {
                            val details = MmsHelper.readMmsDetails(context, mmsId)
                            existing["snippet"] = MmsHelper.snippetForMms(subject, details, mType)
                            existing["date"] = dateMs
                        }
                        if (read == 0) {
                            existing["hasUnread"] = true
                            existing["unreadCount"] = (existing["unreadCount"] as Int) + 1
                        }
                        existing["messageCount"] = (existing["messageCount"] as Int) + 1
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "mergeMmsIntoThreads failed: ${e.message}")
        }
    }
}
