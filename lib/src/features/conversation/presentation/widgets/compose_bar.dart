import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

class ComposeBar extends StatefulWidget {
  final String address;
  final bool isSending;
  final void Function(String body) onSend;
  final void Function(String body, List<String> attachmentPaths)? onSendMms;

  final List<Map<String, dynamic>> simInfoList;
  final int? selectedSimId;
  final void Function(int id)? onSimSelected;
  final String? initialBody;

  const ComposeBar({
    super.key,
    required this.address,
    required this.onSend,
    this.onSendMms,
    this.isSending = false,
    this.initialBody,
    this.simInfoList = const [],
    this.selectedSimId,
    this.onSimSelected,
  });

  @override
  State<ComposeBar> createState() => _ComposeBarState();
}

class _ComposeBarState extends State<ComposeBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  int _charCount = 0;
  Timer? _debounce;
  bool _suppressDraftListener = false;
  final List<PlatformFile> _attachments = [];

  bool get _isGroupThread => widget.address.contains(',');
  bool get _willSendAsMms => _attachments.isNotEmpty || _isGroupThread;

  static const _smsLimit = 160;
  static const _multipartLimit = 153; // GSM-7 chars per part when multipart

  @override
  void initState() {
    super.initState();
    _loadDraft();

    _controller.addListener(() {
      final text = _controller.text;
      setState(() => _charCount = text.length);

      if (_suppressDraftListener) return;

      if (_debounce?.isActive ?? false) _debounce!.cancel();
      _debounce = Timer(const Duration(milliseconds: 1000), () {
        NativeSmsService.saveDraft(widget.address, text);
      });
    });
  }

  Future<void> _loadDraft() async {
    final savedDraft = await NativeSmsService.getDraft(widget.address);
    if (!mounted) return;
    final hasInitialBody =
        widget.initialBody != null && widget.initialBody!.isNotEmpty;
    final textToLoad = hasInitialBody
        ? widget.initialBody!
        : (savedDraft.isNotEmpty ? savedDraft : null);
    if (textToLoad != null) {
      _suppressDraftListener = true;
      _controller.text = textToLoad;
      _charCount = textToLoad.length;
      _suppressDraftListener = false;
    }
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      NativeSmsService.saveDraft(widget.address, _controller.text);
    }
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pickAttachments() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      if (picked.isNotEmpty && mounted) {
        setState(() {
          for (final f in picked) {
            if (f.path != null &&
                !_attachments.any((existing) => existing.path == f.path)) {
              _attachments.add(f);
            }
          }
        });
      }
    } catch (_) {}
  }

  void _send() {
    final text = _controller.text.trim();
    if ((text.isEmpty && _attachments.isEmpty) || widget.isSending) return;
    HapticFeedback.lightImpact();
    _debounce?.cancel();
    if (_willSendAsMms && widget.onSendMms != null) {
      final paths = _attachments
          .map((a) => a.path)
          .whereType<String>()
          .toList();
      widget.onSendMms!(text, paths);
      setState(() => _attachments.clear());
    } else {
      widget.onSend(text);
    }
    NativeSmsService.deleteDraft(widget.address);
    _suppressDraftListener = true;
    _controller.clear();
    _suppressDraftListener = false;
    setState(() => _charCount = 0);
  }

  /// Returns (remaining chars in current part, total parts)
  (int, int) get _smsInfo {
    if (_charCount == 0) return (_smsLimit, 1);
    if (_charCount <= _smsLimit) {
      return (_smsLimit - _charCount, 1);
    }
    final parts = ((_charCount - 1) ~/ _multipartLimit) + 1;
    final usedInCurrentPart = _charCount - (_multipartLimit * (parts - 1));
    final remaining = _multipartLimit - usedInCurrentPart;
    return (remaining, parts);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isEmpty = _charCount == 0 && _attachments.isEmpty;
    final hasText = _charCount > 0;
    final (remaining, parts) = _smsInfo;
    final isNearLimit = remaining <= 20;
    final isMultipart = parts > 1;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          top: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  height: 64,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _attachments.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final att = _attachments[index];
                      final ext = (att.extension ?? '').toLowerCase();
                      final isImg = const {
                        'jpg',
                        'jpeg',
                        'png',
                        'gif',
                        'webp',
                      }.contains(ext);
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            height: 60,
                            constraints: const BoxConstraints(
                              minWidth: 60,
                              maxWidth: 160,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: isImg && att.path != null
                                ? Image.file(
                                    File(att.path!),
                                    width: 60,
                                    height: 60,
                                    fit: BoxFit.cover,
                                  )
                                : Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.attach_file,
                                          size: 16,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            att.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colorScheme.onSurface,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                          Positioned(
                            top: -4,
                            right: -4,
                            child: GestureDetector(
                              onTap: () =>
                                  setState(() => _attachments.removeAt(index)),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: colorScheme.error,
                                  shape: BoxShape.circle,
                                ),
                                padding: const EdgeInsets.all(2),
                                child: Icon(
                                  Icons.close,
                                  size: 12,
                                  color: colorScheme.onError,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onSendMms != null) ...[
                  IconButton(
                    icon: const Icon(Icons.attach_file_rounded),
                    tooltip: 'Attach media (MMS)',
                    color: colorScheme.onSurfaceVariant,
                    onPressed: widget.isSending ? null : _pickAttachments,
                  ),
                ],
                // Text field + char counter
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: _controller,
                          focusNode: _focusNode,
                          maxLines: 5,
                          minLines: 1,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.newline,
                          keyboardType: TextInputType.multiline,
                          style: TextStyle(
                            color: colorScheme.onSurface,
                            fontSize: 15,
                          ),
                          decoration: InputDecoration(
                            hintText: _willSendAsMms
                                ? 'MMS message'
                                : 'Message',
                            hintStyle: TextStyle(
                              color: colorScheme.onSurfaceVariant,
                              fontSize: 15,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                        ),
                        // SMS character counter — shown when typing SMS
                        if (hasText && !_willSendAsMms)
                          Padding(
                            padding: const EdgeInsets.only(
                              right: 14,
                              bottom: 6,
                            ),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Text(
                                isMultipart
                                    ? '$remaining / $parts SMS'
                                    : '$remaining',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isNearLimit
                                      ? colorScheme.error
                                      : colorScheme.onSurfaceVariant,
                                  fontWeight: isNearLimit
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // Send button
                GestureDetector(
                  onTap: (isEmpty || widget.isSending) ? null : _send,
                  onLongPress:
                      (widget.simInfoList.length > 1 &&
                          !isEmpty &&
                          !widget.isSending)
                      ? () => _showSimSwitcher(context)
                      : null,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    decoration: BoxDecoration(
                      color: isEmpty
                          ? colorScheme.surfaceContainerHighest
                          : colorScheme.primary,
                      borderRadius: BorderRadius.circular(
                        24,
                      ), // Pill shape to fit text if needed
                    ),
                    padding: const EdgeInsets.all(12),
                    child: widget.isSending
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.onPrimary,
                            ),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_willSendAsMms && !isEmpty) ...[
                                Text(
                                  'MMS',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onPrimary,
                                  ),
                                ),
                                const SizedBox(width: 4),
                              ] else if (widget.simInfoList.length > 1 &&
                                  !isEmpty) ...[
                                Text(
                                  _getSimLabel(),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onPrimary,
                                  ),
                                ),
                                const SizedBox(width: 4),
                              ],
                              Icon(
                                Icons.send_rounded,
                                size: 20,
                                color: isEmpty
                                    ? colorScheme.onSurfaceVariant
                                    : colorScheme.onPrimary,
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _getSimLabel() {
    if (widget.selectedSimId == null) return 'SIM 1'; // fallback
    final sim = widget.simInfoList.firstWhere(
      (s) => s['subscriptionId'] == widget.selectedSimId,
      orElse: () => widget.simInfoList.first,
    );
    return 'SIM ${(sim['simSlotIndex'] as int) + 1}';
  }

  void _showSimSwitcher(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: widget.simInfoList.map((sim) {
              final isSelected = sim['subscriptionId'] == widget.selectedSimId;
              final name = sim['displayName'] as String;
              final number = sim['number'] as String;
              return ListTile(
                leading: Icon(
                  Icons.sim_card,
                  color: isSelected
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                title: Text(name),
                subtitle: number.isNotEmpty ? Text(number) : null,
                trailing: isSelected ? const Icon(Icons.check) : null,
                onTap: () {
                  widget.onSimSelected?.call(sim['subscriptionId'] as int);
                  Navigator.pop(context);
                },
              );
            }).toList(),
          ),
        );
      },
    );
  }
}
