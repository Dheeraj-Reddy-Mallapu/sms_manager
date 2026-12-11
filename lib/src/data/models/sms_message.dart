import 'dart:convert';

import 'package:equatable/equatable.dart';

class MmsAttachment extends Equatable {
  final int partId;
  final String contentType;
  final String fileName;

  const MmsAttachment({
    required this.partId,
    required this.contentType,
    required this.fileName,
  });

  bool get isImage => contentType.toLowerCase().startsWith('image/');
  bool get isVideo => contentType.toLowerCase().startsWith('video/');
  bool get isAudio => contentType.toLowerCase().startsWith('audio/');
  bool get isVcard => contentType.toLowerCase().contains('vcard');

  factory MmsAttachment.fromMap(Map<String, dynamic> map) {
    return MmsAttachment(
      partId: (map['partId'] as num?)?.toInt() ?? 0,
      contentType: map['contentType'] as String? ?? 'application/octet-stream',
      fileName: map['fileName'] as String? ?? 'attachment',
    );
  }

  Map<String, dynamic> toMap() => {
    'partId': partId,
    'contentType': contentType,
    'fileName': fileName,
  };

  @override
  List<Object?> get props => [partId, contentType, fileName];
}

class SmsMessage extends Equatable {
  final int id;
  final int threadId;
  final String address;
  final String body;
  final int date;
  final bool read;
  final int type; // 1=Inbox, 2=Sent, 3=Draft, 4=Outbox, 5=Failed, 6=Queued
  final bool isStarred;
  final int subscriptionId; // -1 = unknown, 0 = SIM 1, 1 = SIM 2 etc.
  final int status; // -1 = None, 0 = Complete, 32 = Pending, 64 = Failed (as per Telephony.Sms.STATUS)

  /// True for optimistically-inserted outgoing messages that haven't been
  /// confirmed by the native SMS stack yet.
  final bool isOptimistic;

  // MMS fields
  final bool isMms;
  final String? subject;
  final int
  mmsMessageType; // 128=m-send-req, 130=m-notification-ind, 132=m-retrieve-conf
  final List<MmsAttachment> attachments;

  const SmsMessage({
    required this.id,
    required this.threadId,
    required this.address,
    required this.body,
    required this.date,
    required this.read,
    required this.type,
    this.isStarred = false,
    this.subscriptionId = -1,
    this.status = -1,
    this.isOptimistic = false,
    this.isMms = false,
    this.subject,
    this.mmsMessageType = 0,
    this.attachments = const [],
  });

  bool get isOutgoing =>
      type == 2 || type == 3 || type == 4 || type == 5 || type == 6;
  bool get isSent => type == 2;
  bool get isFailed => type == 5;
  bool get isDelivered => status == 0; // STATUS_COMPLETE
  bool get isMmsNotDownloaded =>
      isMms && mmsMessageType == 130 && attachments.isEmpty && body.isEmpty;

  factory SmsMessage.fromMap(Map<String, dynamic> map) {
    List<MmsAttachment> parsedAttachments = const [];
    final rawList = map['attachments'];
    if (rawList is List) {
      parsedAttachments = rawList
          .whereType<Map>()
          .map((e) => MmsAttachment.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } else if (map['attachmentsJson'] is String &&
        (map['attachmentsJson'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(map['attachmentsJson'] as String);
        if (decoded is List) {
          parsedAttachments = decoded
              .whereType<Map>()
              .map((e) => MmsAttachment.fromMap(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (_) {}
    }

    return SmsMessage(
      id: (map['id'] as num?)?.toInt() ?? 0,
      threadId: (map['threadId'] as num?)?.toInt() ?? -1,
      address: map['address'] as String? ?? '',
      body: map['body'] as String? ?? '',
      date: (map['date'] as num?)?.toInt() ?? 0,
      read: ((map['read'] as num?)?.toInt() ?? 0) == 1,
      type: (map['type'] as num?)?.toInt() ?? 1,
      isStarred: ((map['isStarred'] as num?)?.toInt() ?? 0) == 1,
      subscriptionId: (map['subscriptionId'] as num?)?.toInt() ?? -1,
      status: (map['status'] as num?)?.toInt() ?? -1,
      isOptimistic: false, // never persisted
      isMms:
          ((map['isMms'] as num?)?.toInt() ?? 0) == 1 || map['isMms'] == true,
      subject: map['subject'] as String?,
      mmsMessageType: (map['mmsMessageType'] as num?)?.toInt() ?? 0,
      attachments: parsedAttachments,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'threadId': threadId,
      'address': address,
      'body': body,
      'date': date,
      'read': read ? 1 : 0,
      'type': type,
      'isStarred': isStarred ? 1 : 0,
      'subscriptionId': subscriptionId,
      'status': status,
      'isMms': isMms ? 1 : 0,
      'subject': subject,
      'mmsMessageType': mmsMessageType,
      'attachmentsJson': attachments.isEmpty
          ? ''
          : jsonEncode(attachments.map((a) => a.toMap()).toList()),
    };
  }

  SmsMessage copyWith({
    int? id,
    bool? read,
    bool? isStarred,
    bool? isOptimistic,
    int? type,
    int? subscriptionId,
    int? status,
    bool? isMms,
    String? subject,
    int? mmsMessageType,
    List<MmsAttachment>? attachments,
  }) => SmsMessage(
    id: id ?? this.id,
    threadId: threadId,
    address: address,
    body: body,
    date: date,
    read: read ?? this.read,
    type: type ?? this.type,
    isStarred: isStarred ?? this.isStarred,
    subscriptionId: subscriptionId ?? this.subscriptionId,
    status: status ?? this.status,
    isOptimistic: isOptimistic ?? this.isOptimistic,
    isMms: isMms ?? this.isMms,
    subject: subject ?? this.subject,
    mmsMessageType: mmsMessageType ?? this.mmsMessageType,
    attachments: attachments ?? this.attachments,
  );

  @override
  List<Object?> get props => [
    id,
    threadId,
    address,
    body,
    date,
    read,
    type,
    isStarred,
    subscriptionId,
    status,
    isOptimistic,
    isMms,
    subject,
    mmsMessageType,
    attachments,
  ];
}
