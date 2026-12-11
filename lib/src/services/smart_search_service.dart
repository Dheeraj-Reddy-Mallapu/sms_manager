import 'package:sms_manager/src/data/local/database_helper.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/data/models/sms_thread.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Query intent — structured result of parsing a raw search string
// ─────────────────────────────────────────────────────────────────────────────

class QueryIntent {
  final int? startTime;
  final int? endTime;
  final String? dateLabel;
  final List<String> senderHints; // address / contactName patterns
  final List<String> aliasMatchTerms; // raw alias words matched in query
  final String ftsQuery; // sanitized FTS4 MATCH string
  final List<String> numericTerms; // digit substrings for infix LIKE matching
  final List<String>
  searchTokens; // plain text tokens for contact/body matching
  final List<String> highlightTerms; // tokens to highlight in snippets
  final String? notTerm; // post-filter exclusion (FTS4 doesn't support NOT)
  final bool onlyUnread;
  final bool onlyStarred;
  final bool hasExplicitFrom;

  const QueryIntent({
    this.startTime,
    this.endTime,
    this.dateLabel,
    this.senderHints = const [],
    this.aliasMatchTerms = const [],
    this.ftsQuery = '',
    this.numericTerms = const [],
    this.searchTokens = const [],
    this.highlightTerms = const [],
    this.notTerm,
    this.onlyUnread = false,
    this.onlyStarred = false,
    this.hasExplicitFrom = false,
  });

  bool get isEmpty =>
      startTime == null &&
      endTime == null &&
      senderHints.isEmpty &&
      ftsQuery.isEmpty &&
      numericTerms.isEmpty &&
      searchTokens.isEmpty &&
      !onlyUnread &&
      !onlyStarred;
}

class SearchHit {
  final SmsMessage message;
  final SmsThread thread;

  const SearchHit(this.message, this.thread);
}

// ─────────────────────────────────────────────────────────────────────────────
// Sender alias map — normalises brand names to known SMS sender ID patterns
// ─────────────────────────────────────────────────────────────────────────────

const Map<String, List<String>> _senderAliases = {
  // Banks
  'sbi': ['SBI'],
  'hdfc': ['HDFC'],
  'icici': ['ICICI'],
  'axis': ['AXIS'],
  'kotak': ['KOTAK'],
  'indusind': ['INDUS'],
  'yes bank': ['YESBNK', 'YES'],
  'idfc': ['IDFC'],
  'rbl': ['RBL'],
  'au bank': ['AUSFIN'],
  'federal bank': ['FEDBK'],
  'citi': ['CITI'],
  'hsbc': ['HSBC'],
  'pnb': ['PNB'],
  'bob': ['BARODB', 'BARODA'],
  'canara': ['CANBNK'],
  'union bank': ['UNIONB'],
  'central bank': ['CENTBK'],
  'indian bank': ['INDBNK'],
  // Payments / Wallets
  'paytm': ['PAYTM'],
  'phonepe': ['PHONEPE', 'PhonePe'],
  'gpay': ['GPAY'],
  'google pay': ['GPAY'],
  'mobikwik': ['MOBIKW'],
  'freecharge': ['FREECHARGE'],
  // Telcos
  'jio': ['JIO', 'RJIO'],
  'airtel': ['AIRTEL'],
  'vi': ['VI', 'VODAFONE', 'IDEA'],
  'vodafone': ['VODAFONE'],
  'bsnl': ['BSNL'],
  // E-commerce
  'amazon': ['AMAZON', 'AMZNIN'],
  'flipkart': ['FLIPKT', 'FKISKU'],
  'myntra': ['MYNTRA'],
  'meesho': ['MEESHO'],
  'ajio': ['AJIO'],
  'nykaa': ['NYKAA'],
  'snapdeal': ['SNAPDL'],
  // Delivery / Logistics
  'delhivery': ['DELHIV'],
  'bluedart': ['BLUEDART'],
  'dtdc': ['DTDC'],
  'ecom express': ['ECOMEX'],
  'xpressbees': ['XPRESSBEES'],
  // Food
  'zomato': ['ZOMATO'],
  'swiggy': ['SWIGGY'],
  // Travel
  'irctc': ['IRCTCS', 'IRTCTS'],
  'makemytrip': ['MAKEMY', 'MMT'],
  'goibibo': ['GOIBIB'],
  'cleartrip': ['CLEARB'],
  'indigo': ['INDIGP'],
  'air india': ['AIRIND'],
  'spicejet': ['SPIJET'],
  'uber': ['UBERIN'],
  'ola': ['OLACAB'],
  'rapido': ['RAPIDO'],
  'redbus': ['REDBUS'],
  // Grocery
  'bigbasket': ['BIGBSK'],
  'blinkit': ['BLINKT'],
  // Health
  'apollo': ['APPLLO'],
  'practo': ['PRACTO'],
  'netmeds': ['NETMED'],
  'medplus': ['MEDPLS'],
  '1mg': ['1MG'],
  // Govt
  'uidai': ['UIDAIA'],
  'aadhaar': ['UIDAIA'],
  'income tax': ['ITATAX', 'ITAXXX'],
  'epf': ['EPFINB'],
};

List<String> _resolveSender(String token) {
  for (final entry in _senderAliases.entries) {
    if (token == entry.key) return entry.value;
  }
  return [token.toUpperCase()];
}

// ─────────────────────────────────────────────────────────────────────────────
// Smart Query Parser
// ─────────────────────────────────────────────────────────────────────────────

class SmartQueryParser {
  static const Set<String> stopWords = {
    'is',
    'in',
    'at',
    'on',
    'to',
    'by',
    'an',
    'of',
    'for',
    'the',
    'a',
    'from',
    'not',
    'or',
    'and',
  };

  static QueryIntent parse(String rawQuery) {
    String q = rawQuery.trim().toLowerCase();
    int? startTime;
    int? endTime;
    String? dateLabel;
    String? notTerm;
    bool onlyUnread = false;
    bool onlyStarred = false;
    bool hasExplicitFrom = false;
    final senderHints = <String>[];
    final aliasMatchTerms = <String>[];

    final now = DateTime.now();

    // ── 1. TEMPORAL ────────────────────────────────────────────────────────

    // "last/past N days/weeks/months"
    final lastNRe = RegExp(
      r'\b(?:last|past)\s+(\d+)\s+(day|days|week|weeks|month|months)\b',
    );
    final lastNMatch = lastNRe.firstMatch(q);
    if (lastNMatch != null) {
      final n = int.parse(lastNMatch.group(1)!).clamp(1, 3650);
      final unit = lastNMatch.group(2)!;
      q = q.replaceFirst(lastNMatch.group(0)!, ' ');
      final DateTime startDt;
      if (unit.startsWith('day')) {
        final d = now.subtract(Duration(days: n));
        startDt = DateTime(d.year, d.month, d.day);
      } else if (unit.startsWith('week')) {
        final d = now.subtract(Duration(days: n * 7));
        startDt = DateTime(d.year, d.month, d.day);
      } else {
        startDt = DateTime(now.year, now.month - n, now.day);
      }
      startTime = startDt.millisecondsSinceEpoch;
      endTime = now.millisecondsSinceEpoch;
      dateLabel = 'Last $n $unit';
    }

    // "N days/weeks/months ago"
    if (startTime == null) {
      final agoRe = RegExp(
        r'\b(\d+)\s+(day|days|week|weeks|month|months)\s+ago\b',
      );
      final agoMatch = agoRe.firstMatch(q);
      if (agoMatch != null) {
        final n = int.parse(agoMatch.group(1)!).clamp(1, 3650);
        final unit = agoMatch.group(2)!;
        q = q.replaceFirst(agoMatch.group(0)!, ' ');
        final d = unit.startsWith('day')
            ? now.subtract(Duration(days: n))
            : unit.startsWith('week')
            ? now.subtract(Duration(days: n * 7))
            : DateTime(now.year, now.month - n, now.day);
        startTime = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
        endTime = DateTime(
          d.year,
          d.month,
          d.day,
          23,
          59,
          59,
          999,
        ).millisecondsSinceEpoch;
        dateLabel = '$n $unit ago';
      }
    }

    // Common relative keywords with word boundaries
    final relativeEntries = <(String, String, void Function())>[
      (
        'yesterday',
        'Yesterday',
        () {
          final d = now.subtract(const Duration(days: 1));
          startTime = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
          endTime = DateTime(
            d.year,
            d.month,
            d.day,
            23,
            59,
            59,
            999,
          ).millisecondsSinceEpoch;
        },
      ),
      (
        'today',
        'Today',
        () {
          startTime = DateTime(
            now.year,
            now.month,
            now.day,
          ).millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'this week',
        'This week',
        () {
          final monday = now.subtract(Duration(days: now.weekday - 1));
          startTime = DateTime(
            monday.year,
            monday.month,
            monday.day,
          ).millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'last week',
        'Last week',
        () {
          final thisMonday = now.subtract(Duration(days: now.weekday - 1));
          final prevMonday = thisMonday.subtract(const Duration(days: 7));
          final prevSunday = thisMonday.subtract(const Duration(days: 1));
          startTime = DateTime(
            prevMonday.year,
            prevMonday.month,
            prevMonday.day,
          ).millisecondsSinceEpoch;
          endTime = DateTime(
            prevSunday.year,
            prevSunday.month,
            prevSunday.day,
            23,
            59,
            59,
            999,
          ).millisecondsSinceEpoch;
        },
      ),
      (
        'past week',
        'Past 7 days',
        () {
          startTime = now
              .subtract(const Duration(days: 7))
              .millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'this month',
        'This month',
        () {
          startTime = DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'last month',
        'Last month',
        () {
          final prevYear = now.month == 1 ? now.year - 1 : now.year;
          final prevMonth = now.month == 1 ? 12 : now.month - 1;
          startTime = DateTime(prevYear, prevMonth, 1).millisecondsSinceEpoch;
          endTime = DateTime(
            now.year,
            now.month,
            1,
          ).subtract(const Duration(milliseconds: 1)).millisecondsSinceEpoch;
        },
      ),
      (
        'past month',
        'Past 30 days',
        () {
          startTime = now
              .subtract(const Duration(days: 30))
              .millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'this year',
        'This year',
        () {
          startTime = DateTime(now.year, 1, 1).millisecondsSinceEpoch;
          endTime = now.millisecondsSinceEpoch;
        },
      ),
      (
        'last year',
        'Last year',
        () {
          startTime = DateTime(now.year - 1, 1, 1).millisecondsSinceEpoch;
          endTime = DateTime(
            now.year - 1,
            12,
            31,
            23,
            59,
            59,
            999,
          ).millisecondsSinceEpoch;
        },
      ),
      (
        'weekend',
        'Weekend',
        () {
          final daysToSat = (now.weekday % 7 == 6)
              ? 0
              : (now.weekday == 7 ? 1 : now.weekday + 1);
          final sat = now.subtract(Duration(days: daysToSat));
          final sun = sat.add(const Duration(days: 1));
          startTime = DateTime(
            sat.year,
            sat.month,
            sat.day,
          ).millisecondsSinceEpoch;
          endTime = DateTime(
            sun.year,
            sun.month,
            sun.day,
            23,
            59,
            59,
            999,
          ).millisecondsSinceEpoch;
        },
      ),
    ];

    if (startTime == null) {
      for (final (key, label, apply) in relativeEntries) {
        final re = RegExp(r'\b' + RegExp.escape(key) + r'\b');
        if (re.hasMatch(q)) {
          q = q.replaceAll(re, ' ');
          apply();
          dateLabel = label;
          break;
        }
      }
    }

    // Named weekdays
    const weekdays = {
      'monday': 1,
      'tuesday': 2,
      'wednesday': 3,
      'thursday': 4,
      'friday': 5,
      'saturday': 6,
      'sunday': 7,
    };
    if (startTime == null) {
      for (final entry in weekdays.entries) {
        final re = RegExp(r'\b' + entry.key + r'\b');
        if (re.hasMatch(q)) {
          q = q.replaceAll(re, ' ');
          final daysBack = (now.weekday - entry.value + 7) % 7;
          final d = now.subtract(Duration(days: daysBack == 0 ? 7 : daysBack));
          startTime = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
          endTime = DateTime(
            d.year,
            d.month,
            d.day,
            23,
            59,
            59,
            999,
          ).millisecondsSinceEpoch;
          dateLabel = entry.key[0].toUpperCase() + entry.key.substring(1);
          break;
        }
      }
    }

    // Named months with optional year: "jan 2024", "march", "january 2023"
    const monthNames = {
      'january': 1,
      'jan': 1,
      'february': 2,
      'feb': 2,
      'march': 3,
      'mar': 3,
      'april': 4,
      'apr': 4,
      'may': 5,
      'june': 6,
      'jun': 6,
      'july': 7,
      'jul': 7,
      'august': 8,
      'aug': 8,
      'september': 9,
      'sep': 9,
      'sept': 9,
      'october': 10,
      'oct': 10,
      'november': 11,
      'nov': 11,
      'december': 12,
      'dec': 12,
    };

    if (startTime == null) {
      final monthYearRe = RegExp(
        r'\b(january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept?|october|oct|november|nov|december|dec)\s+(\d{4})\b',
      );
      final myMatch = monthYearRe.firstMatch(q);
      if (myMatch != null) {
        final mName = myMatch.group(1)!;
        final month = monthNames[mName]!;
        final year = int.parse(myMatch.group(2)!);
        q = q.replaceFirst(myMatch.group(0)!, ' ');
        startTime = DateTime(year, month, 1).millisecondsSinceEpoch;
        final nextMonth = month == 12
            ? DateTime(year + 1, 1, 1)
            : DateTime(year, month + 1, 1);
        endTime = nextMonth
            .subtract(const Duration(milliseconds: 1))
            .millisecondsSinceEpoch;
        dateLabel = '${mName[0].toUpperCase()}${mName.substring(1)} $year';
      } else {
        final sortedMonths = monthNames.keys.toList()
          ..sort((a, b) => b.length.compareTo(a.length));
        for (final name in sortedMonths) {
          final re = RegExp(r'\b' + name + r'\b');
          if (re.hasMatch(q)) {
            q = q.replaceAll(re, ' ');
            final month = monthNames[name]!;
            final year = month > now.month ? now.year - 1 : now.year;
            startTime = DateTime(year, month, 1).millisecondsSinceEpoch;
            final nextMonth = month == 12
                ? DateTime(year + 1, 1, 1)
                : DateTime(year, month + 1, 1);
            endTime = nextMonth
                .subtract(const Duration(milliseconds: 1))
                .millisecondsSinceEpoch;
            dateLabel = '${name[0].toUpperCase()}${name.substring(1)}';
            break;
          }
        }
      }
    }

    // Explicit year pattern ("in 2025" / "year 2025")
    if (startTime == null) {
      final yearRe = RegExp(r'\b(?:in|year)\s+(20\d{2})\b');
      final yMatch = yearRe.firstMatch(q);
      if (yMatch != null) {
        final year = int.parse(yMatch.group(1)!);
        q = q.replaceFirst(yMatch.group(0)!, ' ');
        startTime = DateTime(year, 1, 1).millisecondsSinceEpoch;
        endTime = DateTime(
          year,
          12,
          31,
          23,
          59,
          59,
          999,
        ).millisecondsSinceEpoch;
        dateLabel = '$year';
      }
    }

    // ── 2. FLAGS ──────────────────────────────────────────────────────────

    final unreadRe = RegExp(r'\bunread\b');
    if (unreadRe.hasMatch(q)) {
      onlyUnread = true;
      q = q.replaceAll(unreadRe, ' ');
    }
    final starredRe = RegExp(r'\b(starred|important)\b');
    if (starredRe.hasMatch(q)) {
      onlyStarred = true;
      q = q.replaceAll(starredRe, ' ');
    }

    // ── 3. SENDER HINTS ──────────────────────────────────────────────────

    final multiWordAliases =
        _senderAliases.keys.where((k) => k.contains(' ')).toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    bool matchedFrom = false;
    for (final alias in multiWordAliases) {
      final re = RegExp(r'\bfrom\s+' + RegExp.escape(alias) + r'\b');
      final m = re.firstMatch(q);
      if (m != null) {
        q = q.replaceFirst(m.group(0)!, ' ');
        senderHints.addAll(_senderAliases[alias]!);
        aliasMatchTerms.add(alias);
        matchedFrom = true;
        hasExplicitFrom = true;
        break;
      }
    }
    if (!matchedFrom) {
      final fromRe = RegExp(r'\bfrom\s+([\w+]+)\b');
      final fromMatch = fromRe.firstMatch(q);
      if (fromMatch != null) {
        final brand = fromMatch.group(1)!.trim();
        q = q.replaceFirst(fromMatch.group(0)!, ' ');
        senderHints.addAll(_resolveSender(brand));
        aliasMatchTerms.add(brand);
        hasExplicitFrom = true;
      }
    }

    // Standalone brand aliases — match on word boundaries only, and remove the
    // brand word from FTS query so e.g. "flipkart order" matches AX-FLIPKT.
    final sortedAliases = _senderAliases.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in sortedAliases) {
      final re = RegExp(r'\b' + RegExp.escape(key) + r'\b');
      if (re.hasMatch(q)) {
        q = q.replaceAll(re, ' ');
        senderHints.addAll(_senderAliases[key]!);
        aliasMatchTerms.add(key);
      }
    }

    // ── 4. NOT TERM ──────────────────────────────────────────────────────

    final notRe = RegExp(r'\bnot\s+(\w+)\b|\s-(\w+)');
    final notMatch = notRe.firstMatch(q);
    if (notMatch != null) {
      notTerm = notMatch.group(1) ?? notMatch.group(2);
      q = q.replaceFirst(notMatch.group(0)!, ' ');
    }

    // ── 5. BUILD FTS & NUMERIC QUERIES ────────────────────────────────────

    q = q.replaceAll(RegExp(r'\s+'), ' ').trim();

    String ftsQuery = '';
    final numericTerms = <String>[];
    final searchTokens = <String>[];
    final highlightTerms = <String>[];

    if (q.isNotEmpty) {
      final phrases = <String>[];
      q = q.replaceAllMapped(RegExp(r'"([^"]+)"'), (m) {
        final phrase = m.group(1)!.trim();
        if (phrase.isNotEmpty) {
          phrases.add('"$phrase"');
          highlightTerms.add(phrase);
        }
        return ' ';
      });

      q = q.trim();
      final hasOr = RegExp(r'\bor\b').hasMatch(q);

      final rawTokens = q
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();

      final ftsTokens = <String>[];
      for (final raw in rawTokens) {
        if (raw == 'or' && hasOr) continue;

        // Check if token is a numeric / phone substring (3+ digits, e.g. "9876" or "+919876")
        final digitsOnly = raw.replaceAll(RegExp(r'\D'), '');
        final isNumericQuery =
            digitsOnly.length >= 3 &&
            RegExp(r'^[\+\d\(\)\-\.]+$').hasMatch(raw);
        if (isNumericQuery) {
          numericTerms.add(digitsOnly);
          highlightTerms.add(digitsOnly);
          continue;
        }

        // Strip FTS4 special characters that can trigger syntax errors
        final cleaned = raw.replaceAll(RegExp(r'[^\w\u0900-\u097F]'), '');
        if (cleaned.length <= 1 || stopWords.contains(cleaned)) continue;

        ftsTokens.add(cleaned);
        searchTokens.add(cleaned);
        highlightTerms.add(cleaned);
      }

      final parts = <String>[...phrases];
      if (hasOr && ftsTokens.isNotEmpty) {
        parts.add(ftsTokens.map((t) => '$t*').join(' OR '));
      } else {
        parts.addAll(ftsTokens.map((t) => '$t*'));
      }

      ftsQuery = parts.where((p) => p.isNotEmpty).join(' ');
    }

    highlightTerms.addAll(aliasMatchTerms);

    return QueryIntent(
      startTime: startTime,
      endTime: endTime,
      dateLabel: dateLabel,
      senderHints: senderHints.toSet().toList(),
      aliasMatchTerms: aliasMatchTerms.toSet().toList(),
      ftsQuery: ftsQuery,
      numericTerms: numericTerms.toSet().toList(),
      searchTokens: searchTokens.toSet().toList(),
      highlightTerms: highlightTerms
          .where((t) => t.length > 1)
          .toSet()
          .toList(),
      notTerm: notTerm,
      onlyUnread: onlyUnread,
      onlyStarred: onlyStarred,
      hasExplicitFrom: hasExplicitFrom,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Smart Search Service
// ─────────────────────────────────────────────────────────────────────────────

class SmartSearchService {
  SmartSearchService._();
  static final SmartSearchService instance = SmartSearchService._();

  static const _selectColumns = '''
    m.*,
    t.contactName AS threadContactName,
    t.contactPhotoUri AS threadContactPhotoUri,
    t.address AS threadAddress,
    t.category AS threadCategory,
    t.messageCount AS threadMessageCount,
    t.unreadCount AS threadUnreadCount,
    t.read AS threadRead,
    t.date AS threadDate,
    t.snippet AS threadSnippet
  ''';

  Future<List<SmsMessage>> search(
    String rawQuery, [
    List<String> filterChips = const [],
  ]) async {
    final hits = await searchWithThreads(rawQuery, filterChips);
    return hits.map((h) => h.message).toList();
  }

  Future<List<SearchHit>> searchWithThreads(
    String rawQuery, [
    List<String> filterChips = const [],
  ]) async {
    if (rawQuery.trim().isEmpty && filterChips.isEmpty) return [];

    final intent = SmartQueryParser.parse(rawQuery);

    // Apply UI filter chips on top of parsed intent
    final onlyUnread = intent.onlyUnread || filterChips.contains('Unread');
    final onlyStarred = intent.onlyStarred || filterChips.contains('Starred');
    final wantsOtp = filterChips.contains('OTP');
    final wantsLink = filterChips.contains('Has Link');
    final wantsFinance = filterChips.contains('Finance');
    final wantsMms = filterChips.contains('MMS');

    final db = await DatabaseHelper.instance.database;

    // ── Build shared WHERE conditions ──────────────────────────────────────
    final conditions = <String>[];
    final args = <dynamic>[];

    if (intent.startTime != null) {
      conditions.add('m.date >= ?');
      args.add(intent.startTime);
    }
    if (intent.endTime != null) {
      conditions.add('m.date <= ?');
      args.add(intent.endTime);
    }
    if (onlyUnread) conditions.add('m.read = 0');
    if (onlyStarred) conditions.add('m.isStarred = 1');

    if (wantsOtp) {
      conditions.add(
        "(m.body LIKE '%otp%' OR m.body LIKE '%code%' OR m.body LIKE '%pin%')",
      );
    }
    if (wantsLink) {
      conditions.add(
        "(m.body LIKE '%http%' OR m.body LIKE '%.com/%' OR m.body LIKE '%.in/%' OR m.body LIKE '%bit.ly%')",
      );
    }
    if (wantsFinance) {
      conditions.add(
        "(m.body LIKE '%rs.%' OR m.body LIKE '%inr%' OR m.body LIKE '%upi%' OR m.body LIKE '%debited%' OR m.body LIKE '%credited%' OR m.body LIKE '%a/c%')",
      );
    }
    if (wantsMms) {
      conditions.add("(m.isMms = 1 OR m.attachmentsJson != '')");
    }

    // Digit-substring matching (e.g. "9876" inside "+919876543210")
    for (final numTerm in intent.numericTerms) {
      final likeNum = '%$numTerm%';
      conditions.add(
        "(m.body LIKE ? OR REPLACE(REPLACE(REPLACE(m.address, ' ', ''), '-', ''), '+', '') LIKE ?)",
      );
      args.addAll([likeNum, likeNum]);
    }

    // Sender hints: match sender ID, contact name, or (for brand aliases) body mention
    if (intent.senderHints.isNotEmpty) {
      final parts = <String>[];
      for (final h in intent.senderHints) {
        parts.add('m.address LIKE ?');
        args.add('%$h%');
      }
      for (final term in intent.aliasMatchTerms) {
        parts.add('t.contactName LIKE ?');
        args.add('%$term%');
        if (!intent.hasExplicitFrom) {
          parts.add('m.body LIKE ?');
          args.add('%$term%');
        }
      }
      conditions.add('(${parts.join(' OR ')})');
    }

    final whereExtra = conditions.isNotEmpty
        ? 'AND ${conditions.join(' AND ')}'
        : '';

    final rowsById = <int, Map<String, dynamic>>{};

    if (intent.ftsQuery.isNotEmpty) {
      final sanitizedFts = intent.ftsQuery.replaceAll('"', '""');
      try {
        final ftsRows = await db.rawQuery(
          '''
          SELECT $_selectColumns
          FROM messages_fts f
          INNER JOIN messages m ON f.docid = m.id
          LEFT JOIN threads t ON m.threadId = t.id
          WHERE f.messages_fts MATCH ? $whereExtra
          ORDER BY m.date DESC
          LIMIT 150
          ''',
          [sanitizedFts, ...args],
        );
        for (final r in ftsRows) {
          rowsById[(r['id'] as num).toInt()] = Map<String, dynamic>.from(r);
        }
      } catch (_) {
        final fallbackConditions = List<String>.from(conditions);
        final fallbackArgs = List<dynamic>.from(args);
        final likePattern = '%${rawQuery.trim()}%';
        fallbackConditions.add(
          '(m.body LIKE ? OR m.address LIKE ? OR t.contactName LIKE ?)',
        );
        fallbackArgs.addAll([likePattern, likePattern, likePattern]);
        final plainRows = await _plainQuery(
          fallbackConditions,
          fallbackArgs,
          db,
        );
        for (final r in plainRows) {
          rowsById[(r['id'] as num).toInt()] = Map<String, dynamic>.from(r);
        }
      }

      // Also match saved contactName when query has plain text tokens
      if (!intent.hasExplicitFrom && intent.searchTokens.isNotEmpty) {
        await _mergeContactNameMatches(
          db: db,
          intent: intent,
          baseConditions: conditions,
          baseArgs: args,
          rowsById: rowsById,
        );
      }
    } else if (conditions.isNotEmpty) {
      final plainRows = await _plainQuery(conditions, args, db);
      for (final r in plainRows) {
        rowsById[(r['id'] as num).toInt()] = Map<String, dynamic>.from(r);
      }
    } else if (filterChips.isEmpty) {
      return [];
    }

    var hits = rowsById.values.map(_rowToSearchHit).toList();
    hits.sort((a, b) => b.message.date.compareTo(a.message.date));
    if (hits.length > 150) {
      hits = hits.sublist(0, 150);
    }

    // ── Post-filter: NOT term (FTS4 doesn't support NOT natively) ─────────
    if (intent.notTerm != null) {
      final notLower = intent.notTerm!.toLowerCase();
      hits = hits
          .where((h) => !h.message.body.toLowerCase().contains(notLower))
          .toList();
    }

    return hits;
  }

  /// Matches messages in threads whose `contactName` matches one of the query
  /// tokens, requiring any *other* tokens to appear in the message body.
  Future<void> _mergeContactNameMatches({
    required dynamic db,
    required QueryIntent intent,
    required List<String> baseConditions,
    required List<dynamic> baseArgs,
    required Map<int, Map<String, dynamic>> rowsById,
  }) async {
    for (final token in intent.searchTokens) {
      final contactConds = List<String>.from(baseConditions);
      final contactArgs = List<dynamic>.from(baseArgs);
      contactConds.add('t.contactName LIKE ?');
      contactArgs.add('%$token%');

      for (final other in intent.searchTokens) {
        if (other == token) continue;
        contactConds.add('m.body LIKE ?');
        contactArgs.add('%$other%');
      }

      final contactRows = await _plainQuery(contactConds, contactArgs, db);
      for (final r in contactRows) {
        rowsById.putIfAbsent(
          (r['id'] as num).toInt(),
          () => Map<String, dynamic>.from(r),
        );
      }
    }
  }

  SearchHit _rowToSearchHit(Map<String, dynamic> r) {
    final msg = SmsMessage.fromMap(r);
    final thread = SmsThread(
      id: msg.threadId,
      recipientIds: '',
      address: (r['threadAddress'] as String?) ?? msg.address,
      messageCount: (r['threadMessageCount'] as num?)?.toInt() ?? 1,
      snippet: (r['threadSnippet'] as String?) ?? msg.body,
      date: (r['threadDate'] as num?)?.toInt() ?? msg.date,
      read: ((r['threadRead'] as num?)?.toInt() ?? (msg.read ? 1 : 0)) == 1,
      unreadCount: (r['threadUnreadCount'] as num?)?.toInt() ?? 0,
      category: (r['threadCategory'] as String?) ?? 'All',
      contactName: r['threadContactName'] as String?,
      contactPhotoUri: r['threadContactPhotoUri'] as String?,
    );
    return SearchHit(msg, thread);
  }

  Future<List<Map<String, dynamic>>> _plainQuery(
    List<String> conditions,
    List<dynamic> args,
    dynamic db,
  ) async {
    final whereClause = conditions.isNotEmpty
        ? 'WHERE ${conditions.join(' AND ')}'
        : '';
    return await db.rawQuery('''
      SELECT $_selectColumns FROM messages m
      LEFT JOIN threads t ON m.threadId = t.id
      $whereClause
      ORDER BY m.date DESC
      LIMIT 150
      ''', args);
  }
}
