import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sms_manager/src/data/local/database_helper.dart';
import 'package:sms_manager/src/data/models/sms_thread.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';
import 'package:sms_manager/src/services/sms_classifier.dart';

class SmsRepository {
  final DatabaseHelper _db = DatabaseHelper.instance;

  static const _keyFullSyncDone = 'full_sync_completed';
  static const _keyV3FullSyncDone = 'sync_v3_mms_full_done';
  static const _keyLastSyncTs = 'last_sync_timestamp';
  bool _isSyncing = false;

  // ── Metadata (SharedPreferences) ─────────────────────────────────────────

  Future<bool> getFullSyncCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getBool(_keyFullSyncDone) ?? false) &&
        (prefs.getBool(_keyV3FullSyncDone) ?? false);
  }

  Future<void> setFullSyncCompleted(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyFullSyncDone, value);
    await prefs.setBool(_keyV3FullSyncDone, value);
  }

  Future<int> getLastSyncTimestamp() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyLastSyncTs) ?? 0;
  }

  Future<void> setLastSyncTimestamp(int timestamp) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLastSyncTs, timestamp);
  }

  // ── Incoming SMS stream ──────────────────────────────────────────────────
  Stream<Map<String, dynamic>> get incomingSmsStream =>
      NativeSmsService.incomingSmsStream;

  // ── System SMS changes ────────────────────────────────────────────────────
  Stream<void> get systemSmsChanges => NativeSmsService.systemSmsChanges;

  // ── Threads ───────────────────────────────────────────────────────────────

  Future<List<SmsThread>> getThreads({
    int limit = 10000,
    int offset = 0,
    bool forceSync = false,
  }) async {
    if (forceSync) {
      return await _fetchAndCacheThreads(limit: limit, offset: offset);
    }
    final cached = await _db.getThreads(limit: limit, offset: offset);
    return cached;
  }

  Future<SmsThread?> getThreadById(int threadId) async {
    return await _db.getThreadById(threadId);
  }

  Future<List<SmsThread>> _fetchAndCacheThreads({
    int limit = 10000,
    int offset = 0,
  }) async {
    final nativeData = await NativeSmsService.fetchThreads(
      limit: limit,
      offset: offset,
    );
    final threads = nativeData
        .map((raw) => _parseAndClassifyThread(raw))
        .toList();
    if (threads.isNotEmpty) {
      await _db.upsertThreads(threads);
    }
    return threads;
  }

  Future<List<SmsThread>> backgroundRefresh({
    int limit = 10000,
    int offset = 0,
  }) async {
    return await _fetchAndCacheThreads(limit: limit, offset: offset);
  }

  Future<void> smartSync({
    int maxLimit = 20000,
    int chunkSize = 500,
    bool forceFull = false,
  }) async {
    await for (final _ in syncThreadsPaginated(
      maxLimit: maxLimit,
      chunkSize: chunkSize,
      forceFull: forceFull,
    )) {}
  }

  Stream<List<SmsThread>> syncThreadsPaginated({
    int maxLimit = 20000,
    int chunkSize = 500,
    bool forceFull = false,
  }) async* {
    if (_isSyncing && !forceFull) {
      yield await _db.getThreads(limit: maxLimit);
      return;
    }
    _isSyncing = true;
    try {
      final fullSyncCompleted = forceFull
          ? false
          : await getFullSyncCompleted();

      if (!fullSyncCompleted) {
        // ── First launch or forced full sync: fetch all threads & reconcile ──
        try {
          final seenThreadIds = <int>{};
          for (int offset = 0; offset < maxLimit; offset += chunkSize) {
            final chunk = await _fetchAndCacheThreads(
              limit: chunkSize,
              offset: offset,
            );
            for (final t in chunk) {
              seenThreadIds.add(t.id);
            }
            yield await _db.getThreads(limit: maxLimit);
            if (chunk.length < chunkSize) break;
          }

          if (seenThreadIds.isNotEmpty) {
            await _db.pruneDeletedThreads(seenThreadIds);
            yield await _db.getThreads(limit: maxLimit);
          }

          await setFullSyncCompleted(true);

          final cached = await _db.getThreads(limit: 1);
          if (cached.isNotEmpty) {
            await setLastSyncTimestamp(cached.first.date);
          }

          // Background message fetch for full-text search
          Future.microtask(() async {
            try {
              int msgOffset = 0;
              while (true) {
                final msgsRaw = await NativeSmsService.fetchAllMessages(
                  limit: 500,
                  offset: msgOffset,
                );
                if (msgsRaw.isEmpty) break;
                final msgs = msgsRaw.map((e) => SmsMessage.fromMap(e)).toList();
                await _db.insertMessages(msgs);
                msgOffset += 500;
              }
            } catch (_) {}
          });
        } catch (_) {
          // Leave full_sync_completed false so we retry next launch
        }
      } else {
        // ── Subsequent launches: delta sync ────────────────────────────────
        final lastSync = await getLastSyncTimestamp();
        try {
          final nativeData = await NativeSmsService.fetchThreadsSince(
            lastSync,
            limit: maxLimit,
          );
          final threads = nativeData
              .map((raw) => _parseAndClassifyThread(raw))
              .toList();

          if (threads.isNotEmpty) {
            await _db.upsertThreads(threads);
            int maxDate = lastSync;
            for (final t in threads) {
              if (t.date > maxDate) maxDate = t.date;
            }
            await setLastSyncTimestamp(maxDate);
          }

          // Recovery: re-fetch messages if messages table is sparse
          final msgCount =
              Sqflite.firstIntValue(
                await _db.database.then(
                  (db) => db.rawQuery('SELECT COUNT(*) FROM messages'),
                ),
              ) ??
              0;
          final threadCount =
              Sqflite.firstIntValue(
                await _db.database.then(
                  (db) => db.rawQuery('SELECT COUNT(*) FROM threads'),
                ),
              ) ??
              0;

          if (msgCount < threadCount) {
            Future.microtask(() async {
              try {
                int msgOffset = 0;
                while (true) {
                  final msgsRaw = await NativeSmsService.fetchAllMessages(
                    limit: 500,
                    offset: msgOffset,
                  );
                  if (msgsRaw.isEmpty) break;
                  final msgs = msgsRaw
                      .map((e) => SmsMessage.fromMap(e))
                      .toList();
                  await _db.insertMessages(msgs);
                  msgOffset += 500;
                }
              } catch (_) {}
            });
          }
        } catch (_) {}

        yield await _db.getThreads(limit: maxLimit);
      }
    } finally {
      _isSyncing = false;
    }
  }

  /// Refreshes a single thread's summary from native Telephony (or deletes it from
  /// SQLite if no messages/drafts remain). Fixes cleared drafts & deleted messages.
  Future<void> refreshThread(int threadId) async {
    final raw = await NativeSmsService.fetchThreadById(threadId);
    if (raw != null) {
      final thread = _parseAndClassifyThread(raw);
      await _db.upsertThread(thread);
    } else {
      await _db.deleteThread(threadId);
    }
  }

  /// Re-checks any thread currently showing a `[Draft]` snippet in SQLite against
  /// native Telephony so cleared drafts disappear immediately and persistently.
  Future<void> reconcileDraftThreads() async {
    final draftThreadIds = await _db.getDraftThreadIds();
    for (final tid in draftThreadIds) {
      await refreshThread(tid);
    }
  }

  // ── SIM Info ──────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getSimInfo() async {
    return await NativeSmsService.getSimInfo();
  }

  // ── Messages ──────────────────────────────────────────────────────────────

  Future<List<SmsMessage>> getMessages(
    int threadId, {
    int limit = 200,
    int offset = 0,
    bool forceSync = false,
  }) async {
    if (!forceSync) {
      final cached = await _db.getMessages(
        threadId,
        limit: limit,
        offset: offset,
      );
      if (cached.isNotEmpty) return cached;
    }

    final nativeData = await NativeSmsService.fetchMessages(
      threadId,
      limit: limit,
      offset: offset,
    );
    final messages = nativeData.map((e) => SmsMessage.fromMap(e)).toList();
    if (messages.isNotEmpty) {
      await _db.insertMessages(messages);
    }
    return messages;
  }

  Future<void> upsertThreadFromIncomingSms(
    Map<String, dynamic> incomingEvent,
  ) async {
    final address = incomingEvent['address'] as String? ?? '';
    final eventThreadId = (incomingEvent['threadId'] as num?)?.toInt();
    final allThreads = await NativeSmsService.fetchThreads(
      limit: 15,
      offset: 0,
    );
    final matched = allThreads.where((t) {
      if (eventThreadId != null &&
          (t['id'] as num?)?.toInt() == eventThreadId) {
        return true;
      }
      final tAddr = t['address'] as String? ?? '';
      return _addressesMatch(tAddr, address);
    }).toList();
    if (matched.isNotEmpty) {
      final thread = _parseAndClassifyThread(matched.first);
      await _db.upsertThread(thread);
      // Also sync recent messages for this thread so search & cache stay current
      await getMessages(thread.id, limit: 20, offset: 0, forceSync: true);
    }
  }

  static bool _addressesMatch(String a, String b) {
    if (a == b) return true;
    final digitsA = a.replaceAll(RegExp(r'\D'), '');
    final digitsB = b.replaceAll(RegExp(r'\D'), '');
    if (digitsA.length >= 7 && digitsB.length >= 7) {
      final tailA = digitsA.length > 10
          ? digitsA.substring(digitsA.length - 10)
          : digitsA;
      final tailB = digitsB.length > 10
          ? digitsB.substring(digitsB.length - 10)
          : digitsB;
      return tailA == tailB;
    }
    return a.toLowerCase() == b.toLowerCase();
  }

  SmsThread _parseAndClassifyThread(dynamic raw) {
    var thread = SmsThread.fromMap(raw as Map<String, dynamic>);
    final category = SmsClassifier.classify(
      address: thread.address,
      body: thread.snippet,
      contactName: thread.contactName,
    );
    return thread.copyWith(
      category: category.isNotEmpty ? category : 'Updates',
    );
  }

  // ── Send / Mark / Delete ──────────────────────────────────────────────────

  Future<bool> sendSms(
    int threadId,
    String address,
    String body, {
    int? subscriptionId,
  }) async {
    int nativeId = -1;
    try {
      nativeId = await NativeSmsService.sendSms(
        address,
        body,
        subscriptionId: subscriptionId,
      );
    } catch (_) {}

    if (nativeId > 0) {
      final msg = SmsMessage(
        id: nativeId,
        threadId: threadId,
        address: address,
        body: body,
        date: DateTime.now().millisecondsSinceEpoch,
        read: true,
        type: 4, // Outbox
        subscriptionId: subscriptionId ?? -1,
      );
      await _db.insertMessages([msg]);
      return true;
    }
    // nativeId == 0 means sent via SmsManager without a Telephony Outbox URI
    return nativeId == 0;
  }

  Future<bool> sendMms(
    int threadId,
    List<String> addresses,
    String body,
    List<String> attachmentPaths, {
    int? subscriptionId,
  }) async {
    final nativeId = await NativeSmsService.sendMms(
      addresses,
      body,
      attachmentPaths,
      subscriptionId: subscriptionId,
    );
    if (nativeId < 0) {
      // Refresh thread messages from native provider so attachments & partIds appear immediately
      await getMessages(threadId, limit: 20, offset: 0, forceSync: true);
      return true;
    }
    return nativeId == 0;
  }

  Future<bool> retryMmsDownload(int messageId) async {
    return await NativeSmsService.retryMmsDownload(messageId);
  }

  Future<void> markThreadAsRead(int threadId) async {
    await NativeSmsService.markAsRead(threadId);
    await _db.markThreadRead(threadId);
  }

  Future<void> markAllAsRead() async {
    await NativeSmsService.markAllAsRead();
    await _db.markAllAsRead();
  }

  Future<void> deleteMessageById(int messageId) async {
    await NativeSmsService.deleteMessage(messageId);
    await _db.deleteMessage(messageId);
  }

  Future<void> setMessageStarred(int messageId, {required bool starred}) async {
    await _db.setMessageStarred(messageId, starred: starred);
  }

  Future<void> deleteThread(int threadId) async {
    await NativeSmsService.deleteThread(threadId);
    await _db.deleteThread(threadId);
  }

  Future<List<int>> searchMessageIdsInThread(int threadId, String query) async {
    return await _db.searchMessageIdsInThread(threadId, query);
  }
}
