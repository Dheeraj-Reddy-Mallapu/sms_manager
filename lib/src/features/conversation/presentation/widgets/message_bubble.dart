import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/core/utils/smart_text_parser.dart';
import 'package:sms_manager/src/features/conversation/presentation/widgets/entity_bottom_sheet.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

/// Bubble position within a group — determines which corners get rounded.
enum BubblePosition { solo, first, middle, last }

class MessageBubble extends StatelessWidget {
  final SmsMessage message;
  final BubblePosition position;
  final bool isSelected;
  final String searchQuery;

  /// Called when user taps or long-presses to open context sheet.
  final void Function(SmsMessage)? onShowMenu;

  /// Called when tapping in multi-select mode.
  final void Function(SmsMessage)? onTap;

  /// Called when tapping "Download" on an undownloaded MMS notification.
  final void Function(SmsMessage)? onRetryMmsDownload;

  const MessageBubble({
    super.key,
    required this.message,
    this.position = BubblePosition.solo,
    this.isSelected = false,
    this.searchQuery = '',
    this.onShowMenu,
    this.onTap,
    this.onRetryMmsDownload,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isOut = message.isOutgoing;

    // Bubble colour
    final bubbleColor = isSelected
        ? colorScheme.primary.withAlpha(50)
        : isOut
        ? colorScheme.primary
        : colorScheme.surfaceContainerHighest;
    final textColor = isOut ? colorScheme.onPrimary : colorScheme.onSurface;
    final timeColor = isOut
        ? colorScheme.onPrimary.withAlpha(179)
        : colorScheme.onSurfaceVariant;

    // Corner radii
    const r = Radius.circular(18);
    const rSmall = Radius.circular(4);
    BorderRadius borderRadius;
    if (isOut) {
      borderRadius = BorderRadius.only(
        topLeft: r,
        bottomLeft: r,
        topRight:
            (position == BubblePosition.solo ||
                position == BubblePosition.first)
            ? r
            : rSmall,
        bottomRight:
            (position == BubblePosition.solo || position == BubblePosition.last)
            ? rSmall
            : r,
      );
    } else {
      borderRadius = BorderRadius.only(
        topRight: r,
        bottomRight: r,
        topLeft:
            (position == BubblePosition.solo ||
                position == BubblePosition.first)
            ? r
            : rSmall,
        bottomLeft:
            (position == BubblePosition.solo || position == BubblePosition.last)
            ? rSmall
            : r,
      );
    }

    final timeStr = DateFormat.jm().format(
      DateTime.fromMillisecondsSinceEpoch(message.date),
    );

    final bool showTime =
        position == BubblePosition.solo || position == BubblePosition.last;

    final double topPadding =
        (position == BubblePosition.first || position == BubblePosition.solo)
        ? 6
        : 1.5;

    return GestureDetector(
      onLongPress: () {
        HapticFeedback.mediumImpact();
        if (onTap != null) {
          // Multi-select mode: toggle select
          onTap?.call(message);
        } else {
          onShowMenu?.call(message);
        }
      },
      onTap: () {
        if (onTap != null) {
          onTap?.call(message);
        } else {
          onShowMenu?.call(message);
        }
      },
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: EdgeInsets.only(
          top: topPadding,
          bottom: 0,
          left: isOut ? 48 : 8,
          right: isOut ? 8 : 48,
        ),
        child: Row(
          mainAxisAlignment: isOut
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  color: bubbleColor,
                  borderRadius: borderRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(15),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: isOut
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    if (message.isMms &&
                        message.subject != null &&
                        message.subject!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          message.subject!,
                          style: TextStyle(
                            color: textColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    if (message.isMmsNotDownloaded)
                      _buildMmsDownloadCard(context, textColor),
                    if (message.attachments.isNotEmpty)
                      _buildMmsAttachments(context, textColor),
                    if (message.body.isNotEmpty || !message.isMms)
                      _buildBody(context, textColor),
                    if (message.isMms && message.isFailed)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'MMS failed · Check mobile data & carrier MMS support',
                          style: TextStyle(
                            fontSize: 11,
                            color: isOut
                                ? colorScheme.onPrimary.withAlpha(220)
                                : colorScheme.error,
                          ),
                        ),
                      ),
                    if (showTime)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.isStarred) ...[
                              Icon(
                                Icons.star_rounded,
                                size: 10,
                                color: timeColor,
                              ),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              timeStr,
                              style: TextStyle(fontSize: 10, color: timeColor),
                            ),
                            if (isOut) ...[
                              const SizedBox(width: 4),
                              _statusIcon(timeColor),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, Color textColor) {
    final body = message.body;
    if (searchQuery.isNotEmpty) {
      return _buildSearchHighlight(body, textColor);
    }

    final tokens = SmartTextParser.parse(body);
    final otps = tokens.where((t) => t.type == TokenType.otp).toList();

    Widget content = _buildSmartText(tokens, textColor, context);

    if (otps.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          content,
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: otps.map((otp) {
              return ActionChip(
                label: Text('Copy ${otp.text}'),
                avatar: const Icon(Icons.copy, size: 16),
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                labelStyle: TextStyle(
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.bold,
                ),
                side: BorderSide.none,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: otp.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Code copied'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
              );
            }).toList(),
          ),
        ],
      );
    }

    return content;
  }

  Widget _buildSearchHighlight(String body, Color textColor) {
    final lower = body.toLowerCase();
    final queryLower = searchQuery.toLowerCase();
    final spans = <TextSpan>[];
    int start = 0;
    while (true) {
      final idx = lower.indexOf(queryLower, start);
      if (idx == -1) {
        spans.add(TextSpan(text: body.substring(start)));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: body.substring(start, idx)));
      }
      spans.add(
        TextSpan(
          text: body.substring(idx, idx + searchQuery.length),
          style: const TextStyle(
            backgroundColor: Color(0xFFFFEB3B),
            color: Colors.black,
          ),
        ),
      );
      start = idx + searchQuery.length;
    }
    return Text.rich(
      TextSpan(children: spans),
      style: TextStyle(color: textColor, fontSize: 15),
    );
  }

  Widget _buildSmartText(
    List<MessageToken> tokens,
    Color textColor,
    BuildContext context,
  ) {
    if (tokens.isEmpty) return const SizedBox.shrink();

    final spans = <InlineSpan>[];
    for (final token in tokens) {
      if (token.type == TokenType.text) {
        spans.add(TextSpan(text: token.text));
      } else {
        IconData? iconData;
        switch (token.type) {
          case TokenType.url:
            iconData = Icons.language;
            break;
          case TokenType.phone:
            iconData = Icons.phone;
            break;
          case TokenType.email:
            iconData = Icons.mail;
            break;
          case TokenType.date:
            iconData = Icons.calendar_today;
            break;
          case TokenType.otp:
            iconData = Icons.password;
            break;
          default:
            break;
        }

        if (iconData != null) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 2, left: 2),
                child: Icon(
                  iconData,
                  size: 14,
                  color: textColor.withValues(alpha: 0.8),
                ),
              ),
            ),
          );
        }

        spans.add(
          TextSpan(
            text: token.text,
            style: TextStyle(
              color: textColor,
              decoration: TextDecoration.underline,
              fontWeight: FontWeight.w600,
            ),
            recognizer: TapGestureRecognizer()
              ..onTap = () {
                showEntityBottomSheet(context, token);
              },
          ),
        );
      }
    }

    return Text.rich(
      TextSpan(children: spans),
      style: TextStyle(color: textColor, fontSize: 15),
    );
  }

  Widget _statusIcon(Color color) {
    if (message.isFailed) {
      return Icon(Icons.error_outline, size: 12, color: Colors.red.shade300);
    }
    if (message.type == 4 || message.type == 6) {
      // Outbox (Sending) or Queued
      return SizedBox(
        width: 10,
        height: 10,
        child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
      );
    }
    if (message.isDelivered) {
      return Icon(Icons.done_all, size: 12, color: color); // Delivered
    }
    return Icon(Icons.done, size: 12, color: color); // Sent but not delivered
  }

  Widget _buildMmsDownloadCard(BuildContext context, Color textColor) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.mms_outlined, size: 18, color: textColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'MMS not downloaded',
              style: TextStyle(color: textColor, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          ActionChip(
            label: const Text('Download', style: TextStyle(fontSize: 12)),
            backgroundColor: colorScheme.primaryContainer,
            labelStyle: TextStyle(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
            onPressed: () => onRetryMmsDownload?.call(message),
          ),
        ],
      ),
    );
  }

  Widget _buildMmsAttachments(BuildContext context, Color textColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: message.attachments.map((att) {
        if (att.isImage) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _MmsImageAttachment(attachment: att),
          );
        }
        IconData icon = Icons.attach_file_rounded;
        if (att.isVideo) icon = Icons.videocam_outlined;
        if (att.isAudio) icon = Icons.audiotrack_outlined;
        if (att.isVcard) icon = Icons.contact_page_outlined;
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => NativeSmsService.openMmsPart(
              att.partId,
              att.contentType,
              fileName: att.fileName,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withAlpha(20),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: textColor),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      att.fileName,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: Icon(
                      Icons.download_rounded,
                      size: 18,
                      color: textColor,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    tooltip: 'Save to Downloads',
                    onPressed: () async {
                      final saved = await NativeSmsService.saveMmsPart(
                        att.partId,
                        att.contentType,
                        fileName: att.fileName,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              saved != null
                                  ? 'Saved $saved to Downloads'
                                  : 'Failed to save attachment',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _MmsImageAttachment extends StatefulWidget {
  final MmsAttachment attachment;
  const _MmsImageAttachment({required this.attachment});

  @override
  State<_MmsImageAttachment> createState() => _MmsImageAttachmentState();
}

class _MmsImageAttachmentState extends State<_MmsImageAttachment> {
  static final Map<int, Uint8List?> _imageCache = {};
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final partId = widget.attachment.partId;
    if (_imageCache.containsKey(partId)) {
      if (mounted) {
        setState(() {
          _bytes = _imageCache[partId];
          _loading = false;
        });
      }
      return;
    }
    final data = await NativeSmsService.getMmsPartBytes(partId);
    if (_imageCache.length > 60) {
      _imageCache.remove(_imageCache.keys.first);
    }
    _imageCache[partId] = data;
    if (mounted) {
      setState(() {
        _bytes = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => NativeSmsService.openMmsPart(
        widget.attachment.partId,
        widget.attachment.contentType,
        fileName: widget.attachment.fileName,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: _loading
            ? Container(
                width: 200,
                height: 150,
                color: Colors.black.withAlpha(20),
                child: const Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            : _bytes != null
            ? ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 240,
                  maxHeight: 260,
                ),
                child: Image.memory(_bytes!, fit: BoxFit.cover),
              )
            : Container(
                padding: const EdgeInsets.all(12),
                color: Colors.black.withAlpha(20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.broken_image_outlined, size: 18),
                    const SizedBox(width: 6),
                    Text(widget.attachment.fileName),
                  ],
                ),
              ),
      ),
    );
  }
}
