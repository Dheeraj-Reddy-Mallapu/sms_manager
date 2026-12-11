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
    fun fetchThreadsSince(context: Context, timestamp: Long, limit: Int = 1000): List<Map<String, Any?>> {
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

        if (updatedThreadIds.isEmpty()) return emptyList()

        val threadOrder = mutableListOf<Long>()
        val threadData = mutableMapOf<Long, MutableMap<String, Any?>>()

        // Query in chunks of 500 thread IDs to stay well below SQLite bind-parameter limits (999)
        for (chunk in updatedThreadIds.chunked(500)) {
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
        }.take(limit)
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
     * Fetches messages for a single thread. Uses manual pagination 
     * to avoid OEM Bundle bugs and Android 11+ sortOrder bans.
     */
    fun fetchMessages(context: Context, threadId: Long?, limit: Int, offset: Int): List<Map<String, Any?>> {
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
            Log.d(TAG, "fetchMessages(thread=$threadId): ${c.count} total rows available")
            
            // Manually paginate to avoid OEM Bundle bugs and Android 11+ sortOrder bans
            if (offset > 0) {
                if (!c.moveToPosition(offset - 1)) return emptyList()
            }
            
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
            while (c.moveToNext() && count < limit) {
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
                    "status"         to status
                ))
                count++
            }
        } ?: Log.e(TAG, "SMS content resolver returned null for fetchMessages")

        return messages
    }
}
