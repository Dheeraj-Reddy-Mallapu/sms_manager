import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sms_manager/src/data/models/sms_thread.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('sms_manager.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // ── FTS4 for full-text search over message bodies ─────────────────
      await db.execute('''
CREATE VIRTUAL TABLE messages_fts USING fts4(
  content='messages',
  body,
  address
)
''');
      // Populate existing messages into FTS
      await db.execute(
        'INSERT INTO messages_fts(docid, body, address) SELECT id, body, address FROM messages;',
      );

      // Auto-sync FTS index with messages table
      await db.execute('''
CREATE TRIGGER messages_ai AFTER INSERT ON messages BEGIN
  INSERT INTO messages_fts(docid, body, address) VALUES (new.id, new.body, new.address);
END;
''');
      await db.execute('''
CREATE TRIGGER messages_ad AFTER DELETE ON messages BEGIN
  DELETE FROM messages_fts WHERE docid = old.id;
END;
''');
      await db.execute('''
CREATE TRIGGER messages_au AFTER UPDATE ON messages BEGIN
  DELETE FROM messages_fts WHERE docid = old.id;
  INSERT INTO messages_fts(docid, body, address) VALUES (new.id, new.body, new.address);
END;
''');
    }
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE messages ADD COLUMN isMms INTEGER NOT NULL DEFAULT 0;',
      );
      await db.execute('ALTER TABLE messages ADD COLUMN subject TEXT;');
      await db.execute(
        'ALTER TABLE messages ADD COLUMN mmsMessageType INTEGER NOT NULL DEFAULT 0;',
      );
      await db.execute(
        "ALTER TABLE messages ADD COLUMN attachmentsJson TEXT NOT NULL DEFAULT '';",
      );
    }
    if (oldVersion < 4) {
      await _createIndexes(db);
    }
  }

  Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_thread_date ON messages(threadId, date DESC);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_date ON messages(date DESC);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_starred ON messages(isStarred);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_threads_date ON threads(date DESC);',
    );
  }

  Future<void> _createDB(Database db, int version) async {
    // ── Threads ──────────────────────────────────────────────────────
    await db.execute('''
CREATE TABLE threads (
  id            INTEGER PRIMARY KEY,
  recipientIds  TEXT    NOT NULL DEFAULT '',
  address       TEXT    NOT NULL DEFAULT '',
  messageCount  INTEGER NOT NULL DEFAULT 0,
  snippet       TEXT    NOT NULL DEFAULT '',
  date          INTEGER NOT NULL DEFAULT 0,
  read          INTEGER NOT NULL DEFAULT 1,
  unreadCount   INTEGER NOT NULL DEFAULT 0,
  category      TEXT    NOT NULL DEFAULT '',
  contactName   TEXT,
  contactPhotoUri TEXT,
  isArchived    INTEGER NOT NULL DEFAULT 0,
  isMuted       INTEGER NOT NULL DEFAULT 0,
  isBlocked     INTEGER NOT NULL DEFAULT 0
)
''');

    // ── Messages ─────────────────────────────────────────────────────
    await db.execute('''
CREATE TABLE messages (
  id              INTEGER PRIMARY KEY,
  threadId        INTEGER NOT NULL,
  address         TEXT    NOT NULL DEFAULT '',
  body            TEXT    NOT NULL DEFAULT '',
  date            INTEGER NOT NULL DEFAULT 0,
  read            INTEGER NOT NULL DEFAULT 1,
  type            INTEGER NOT NULL DEFAULT 1,
  isStarred       INTEGER NOT NULL DEFAULT 0,
  subscriptionId  INTEGER NOT NULL DEFAULT -1,
  status          INTEGER NOT NULL DEFAULT -1,
  isMms           INTEGER NOT NULL DEFAULT 0,
  subject         TEXT,
  mmsMessageType  INTEGER NOT NULL DEFAULT 0,
  attachmentsJson TEXT    NOT NULL DEFAULT ''
)
''');

    // ── FTS4 for full-text search over message bodies ─────────────────
    await db.execute('''
CREATE VIRTUAL TABLE messages_fts USING fts4(
  content='messages',
  body,
  address
)
''');

    // Auto-sync FTS index with messages table
    await db.execute('''
CREATE TRIGGER messages_ai AFTER INSERT ON messages BEGIN
  INSERT INTO messages_fts(docid, body, address) VALUES (new.id, new.body, new.address);
END;
''');
    await db.execute('''
CREATE TRIGGER messages_ad AFTER DELETE ON messages BEGIN
  DELETE FROM messages_fts WHERE docid = old.id;
END;
''');
    await db.execute('''
CREATE TRIGGER messages_au AFTER UPDATE ON messages BEGIN
  DELETE FROM messages_fts WHERE docid = old.id;
  INSERT INTO messages_fts(docid, body, address) VALUES (new.id, new.body, new.address);
END;
''');

    await _createIndexes(db);
  }

  // ── Threads ──────────────────────────────────────────────────────────────

  Future<void> upsertThread(SmsThread thread) async {
    await upsertThreads([thread]);
  }

  Future<void> upsertThreads(List<SmsThread> threads) async {
    if (threads.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      // Preserve local-only flags (isArchived, isMuted, isBlocked) across syncs
      final flaggedRows = await txn.query(
        'threads',
        columns: ['id', 'isArchived', 'isMuted', 'isBlocked'],
        where: 'isArchived = 1 OR isMuted = 1 OR isBlocked = 1',
      );
      final flagsById = <int, Map<String, Object?>>{
        for (final r in flaggedRows) (r['id'] as num).toInt(): r,
      };

      final batch = txn.batch();
      for (final t in threads) {
        final flags = flagsById[t.id];
        final toSave = flags == null
            ? t
            : t.copyWith(
                isArchived: ((flags['isArchived'] as num?)?.toInt() ?? 0) == 1,
                isMuted: ((flags['isMuted'] as num?)?.toInt() ?? 0) == 1,
                isBlocked: ((flags['isBlocked'] as num?)?.toInt() ?? 0) == 1,
              );
        batch.insert(
          'threads',
          toSave.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> pruneDeletedThreads(Set<int> validThreadIds) async {
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query('threads', columns: ['id']);
      final staleIds = rows
          .map((r) => (r['id'] as num).toInt())
          .where((id) => !validThreadIds.contains(id))
          .toList();
      if (staleIds.isEmpty) return;

      for (int i = 0; i < staleIds.length; i += 500) {
        final chunk = staleIds.sublist(
          i,
          (i + 500) > staleIds.length ? staleIds.length : i + 500,
        );
        final placeholders = List.filled(chunk.length, '?').join(',');
        await txn.delete(
          'threads',
          where: 'id IN ($placeholders)',
          whereArgs: chunk,
        );
        await txn.delete(
          'messages',
          where: 'threadId IN ($placeholders)',
          whereArgs: chunk,
        );
      }
    });
  }

  Future<List<SmsThread>> getThreads({
    int limit = 10000,
    int offset = 0,
  }) async {
    final db = await database;
    final sql = '''
      SELECT t.*,
             CASE WHEN SUM(m.isStarred) > 0 THEN 1 ELSE 0 END AS hasStarredMessages
      FROM threads t
      LEFT JOIN messages m ON t.id = m.threadId
      WHERE t.isBlocked = 0
      GROUP BY t.id
      ORDER BY t.date DESC
      LIMIT ? OFFSET ?
    ''';
    final maps = await db.rawQuery(sql, [limit, offset]);
    return maps.map((m) => SmsThread.fromMap(m)).toList();
  }

  Future<List<int>> getDraftThreadIds() async {
    final db = await database;
    final rows = await db.query(
      'threads',
      columns: ['id'],
      where: "snippet LIKE '[Draft] %'",
    );
    return rows.map((r) => (r['id'] as num).toInt()).toList();
  }

  Future<SmsThread?> getThreadById(int threadId) async {
    final db = await database;
    final maps = await db.query(
      'threads',
      where: 'id = ?',
      whereArgs: [threadId],
      limit: 1,
    );
    return maps.isNotEmpty ? SmsThread.fromMap(maps.first) : null;
  }

  Future<void> markThreadRead(int threadId) async {
    final db = await database;
    await db.update(
      'threads',
      {'read': 1, 'unreadCount': 0},
      where: 'id = ?',
      whereArgs: [threadId],
    );
    await db.update(
      'messages',
      {'read': 1},
      where: 'threadId = ?',
      whereArgs: [threadId],
    );
  }

  Future<void> markAllAsRead() async {
    final db = await database;
    await db.update('threads', {
      'read': 1,
      'unreadCount': 0,
    }, where: 'read = 0');
    await db.update('messages', {'read': 1}, where: 'read = 0');
  }

  Future<void> updateThreadCategory(int threadId, String category) async {
    final db = await database;
    await db.update(
      'threads',
      {'category': category},
      where: 'id = ?',
      whereArgs: [threadId],
    );
  }

  Future<void> setThreadBlocked(int threadId, {required bool blocked}) async {
    final db = await database;
    await db.update(
      'threads',
      {'isBlocked': blocked ? 1 : 0},
      where: 'id = ?',
      whereArgs: [threadId],
    );
  }

  Future<void> deleteThread(int threadId) async {
    final db = await database;
    await db.delete('threads', where: 'id = ?', whereArgs: [threadId]);
    await db.delete('messages', where: 'threadId = ?', whereArgs: [threadId]);
  }

  // ── Messages ─────────────────────────────────────────────────────────────

  Future<void> insertMessages(List<SmsMessage> messages) async {
    if (messages.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      // Preserve local-only isStarred flag across native syncs
      final starredRows = await txn.query(
        'messages',
        columns: ['id'],
        where: 'isStarred = 1',
      );
      final starredIds = {
        for (final r in starredRows) (r['id'] as num).toInt(),
      };

      final batch = txn.batch();
      for (final m in messages) {
        final toSave = starredIds.contains(m.id)
            ? m.copyWith(isStarred: true)
            : m;
        batch.insert(
          'messages',
          toSave.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Returns messages ordered newest-first; caller reverses for display.
  Future<List<SmsMessage>> getMessages(
    int threadId, {
    int limit = 50,
    int offset = 0,
  }) async {
    final db = await database;
    final maps = await db.query(
      'messages',
      where: 'threadId = ?',
      whereArgs: [threadId],
      orderBy: 'date DESC',
      limit: limit,
      offset: offset,
    );
    return maps.map((m) => SmsMessage.fromMap(m)).toList();
  }

  Future<List<int>> searchMessageIdsInThread(int threadId, String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final db = await database;
    final pattern = '%$trimmed%';
    final rows = await db.query(
      'messages',
      columns: ['id'],
      where: 'threadId = ? AND (body LIKE ? OR subject LIKE ?)',
      whereArgs: [threadId, pattern, pattern],
      orderBy: 'date DESC',
    );
    return rows.map((r) => (r['id'] as num).toInt()).toList();
  }

  Future<int> getMessageCount(int threadId) async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM messages WHERE threadId = ?',
      [threadId],
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  Future<void> deleteMessage(int messageId) async {
    final db = await database;
    await db.delete('messages', where: 'id = ?', whereArgs: [messageId]);
  }

  Future<void> setMessageStarred(int messageId, {required bool starred}) async {
    final db = await database;
    await db.update(
      'messages',
      {'isStarred': starred ? 1 : 0},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> close() async {
    final db = await database;
    db.close();
  }
}
