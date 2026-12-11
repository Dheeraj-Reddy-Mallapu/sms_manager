import 'package:flutter_test/flutter_test.dart';
import 'package:sms_manager/src/core/utils/date_formatter.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/features/conversation/presentation/bloc/conversation_bloc.dart';
import 'package:sms_manager/src/services/smart_search_service.dart';

void main() {
  group('DateFormatter calendar-day checks', () {
    test('yesterday late night is not treated as Today', () {
      final now = DateTime.now();
      final yesterdayLate = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(minutes: 1));
      final ms = yesterdayLate.millisecondsSinceEpoch;

      expect(DateFormatter.formatTimelineDate(ms), 'Yesterday');
      // formatShortDate returns weekday name when diff == 1, not time of day
      expect(DateFormatter.formatShortDate(ms), isNot(contains(':')));
    });

    test('today earlier returns Today and time string', () {
      final now = DateTime.now();
      final startOfToday = DateTime(now.year, now.month, now.day);
      final ms = startOfToday.millisecondsSinceEpoch;

      expect(DateFormatter.formatTimelineDate(ms), 'Today');
      expect(DateFormatter.formatShortDate(ms), contains(':'));
    });
  });

  group('SmartQueryParser sender hints', () {
    test('single-word "from <brand>" does not swallow following keyword', () {
      final intent = SmartQueryParser.parse('from sbi otp');
      expect(intent.senderHints, contains('SBI'));
      expect(intent.ftsQuery, contains('otp*'));
    });

    test('multi-word "from <brand>" resolves known alias cleanly', () {
      final intent = SmartQueryParser.parse('from yes bank otp');
      expect(intent.senderHints, containsAll(['YESBNK', 'YES']));
      expect(intent.ftsQuery, contains('otp*'));
    });
  });

  group('SmsMessage.copyWith', () {
    test('preserves status when updating read or isStarred', () {
      const msg = SmsMessage(
        id: 1,
        threadId: 10,
        address: '+1234567890',
        body: 'Hello',
        date: 1700000000000,
        read: false,
        type: 2,
        status: 0,
      );

      final readMsg = msg.copyWith(read: true);
      expect(readMsg.status, 0);
      expect(readMsg.isDelivered, isTrue);

      final starredMsg = readMsg.copyWith(isStarred: true);
      expect(starredMsg.status, 0);
      expect(starredMsg.isStarred, isTrue);
    });
  });

  group('MMS model & attachment serialization', () {
    test('SmsMessage roundtrips MMS fields and negative ID safely', () {
      final msg = SmsMessage.fromMap({
        'id': -42,
        'threadId': 7,
        'address': '+919876543210',
        'body': 'Photo attached',
        'date': 1700000000000,
        'read': 1,
        'type': 1,
        'isMms': 1,
        'subject': 'Trip',
        'mmsMessageType': 132,
        'attachments': [
          {'partId': 101, 'contentType': 'image/jpeg', 'fileName': 'photo.jpg'},
        ],
      });

      expect(msg.id, -42);
      expect(msg.isMms, isTrue);
      expect(msg.subject, 'Trip');
      expect(msg.attachments.length, 1);
      expect(msg.attachments.first.isImage, isTrue);
      expect(msg.isMmsNotDownloaded, isFalse);

      final map = msg.toMap();
      final decoded = SmsMessage.fromMap(map);
      expect(decoded, msg);
    });
  });

  group('ConversationBloc unread target selection', () {
    test('picks the oldest unread incoming message in DESC order', () {
      const messages = [
        SmsMessage(
          id: 30,
          threadId: 1,
          address: '+911234567890',
          body: 'Newest unread',
          date: 3000,
          read: false,
          type: 1,
        ),
        SmsMessage(
          id: 20,
          threadId: 1,
          address: '+911234567890',
          body: 'First unread',
          date: 2000,
          read: false,
          type: 1,
        ),
        SmsMessage(
          id: 15,
          threadId: 1,
          address: '+911234567890',
          body: 'Outgoing unread-flag ignored',
          date: 1500,
          read: false,
          type: 2,
        ),
        SmsMessage(
          id: 10,
          threadId: 1,
          address: '+911234567890',
          body: 'Older read',
          date: 1000,
          read: true,
          type: 1,
        ),
      ];

      expect(ConversationBloc.findFirstUnreadMessageId(messages), 20);
    });

    test(
      'SmartQueryParser extracts numeric substring terms and avoids FTS',
      () {
        final intent = SmartQueryParser.parse('9876');
        expect(intent.numericTerms, ['9876']);
        expect(intent.ftsQuery, isEmpty);
      },
    );

    test('SmartQueryParser uses word boundaries for brand aliases', () {
      final videoIntent = SmartQueryParser.parse('video call');
      expect(videoIntent.senderHints, isEmpty);

      final flipkartIntent = SmartQueryParser.parse('flipkart order');
      expect(flipkartIntent.senderHints, ['FLIPKT', 'FKISKU']);
      expect(flipkartIntent.ftsQuery, 'order*');
    });

    test('SmartQueryParser computes calendar boundaries for last month', () {
      final intent = SmartQueryParser.parse('last month');
      final now = DateTime.now();
      final expectedStart = DateTime(now.year, now.month - 1, 1);
      final expectedEnd = DateTime(now.year, now.month, 0, 23, 59, 59, 999);

      expect(intent.dateLabel, 'Last month');
      expect(intent.startTime, expectedStart.millisecondsSinceEpoch);
      expect(intent.endTime, expectedEnd.millisecondsSinceEpoch);
    });
  });
}
