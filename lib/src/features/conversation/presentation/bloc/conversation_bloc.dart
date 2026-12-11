import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/data/repositories/sms_repository.dart';

// ── Events ───────────────────────────────────────────────────────────────────

abstract class ConversationEvent extends Equatable {
  const ConversationEvent();
  @override
  List<Object?> get props => [];
}

class LoadMessages extends ConversationEvent {
  final int threadId;
  final String address;
  final int? highlightMessageId;
  final int? targetDate;
  const LoadMessages(
    this.threadId, {
    this.address = '',
    this.highlightMessageId,
    this.targetDate,
  });
  @override
  List<Object?> get props => [
    threadId,
    address,
    highlightMessageId,
    targetDate,
  ];
}

class LoadMoreMessages extends ConversationEvent {
  final int threadId;
  const LoadMoreMessages(this.threadId);
  @override
  List<Object?> get props => [threadId];
}

class SendMessage extends ConversationEvent {
  final int threadId;
  final String address;
  final String body;
  final SmsMessage? replyTo; // for quoted reply context
  const SendMessage({
    required this.threadId,
    required this.address,
    required this.body,
    this.replyTo,
  });
  @override
  List<Object?> get props => [threadId, address, body];
}

class SendMms extends ConversationEvent {
  final int threadId;
  final List<String> addresses;
  final String body;
  final List<String> attachmentPaths;
  const SendMms({
    required this.threadId,
    required this.addresses,
    required this.body,
    required this.attachmentPaths,
  });
  @override
  List<Object?> get props => [threadId, addresses, body, attachmentPaths];
}

class RetryMmsDownload extends ConversationEvent {
  final int messageId;
  const RetryMmsDownload(this.messageId);
  @override
  List<Object?> get props => [messageId];
}

class DeleteMessage extends ConversationEvent {
  final int messageId;
  const DeleteMessage(this.messageId);
  @override
  List<Object?> get props => [messageId];
}

class ToggleStarMessage extends ConversationEvent {
  final SmsMessage message;
  const ToggleStarMessage(this.message);
  @override
  List<Object?> get props => [message.id];
}

class SelectMessage extends ConversationEvent {
  final int messageId;
  const SelectMessage(this.messageId);
  @override
  List<Object?> get props => [messageId];
}

class ClearSelection extends ConversationEvent {
  const ClearSelection();
}

class SearchMessages extends ConversationEvent {
  final String query;
  const SearchMessages(this.query);
  @override
  List<Object?> get props => [query];
}

class StepSearchMatch extends ConversationEvent {
  /// +1 moves toward older matches (up), -1 moves toward newer matches (down).
  final int delta;
  const StepSearchMatch(this.delta);
  @override
  List<Object?> get props => [delta];
}

class ClearSearch extends ConversationEvent {
  const ClearSearch();
}

class MarkVisibleAsRead extends ConversationEvent {
  final int threadId;
  final List<int> messageIds;
  const MarkVisibleAsRead(this.threadId, this.messageIds);
  @override
  List<Object?> get props => [threadId, messageIds];
}

class IncomingMessageReceived extends ConversationEvent {
  final Map<dynamic, dynamic> data;
  const IncomingMessageReceived(this.data);
  @override
  List<Object?> get props => [data];
}

class SystemMessagesChanged extends ConversationEvent {
  const SystemMessagesChanged();
}

class DeleteConversation extends ConversationEvent {
  final int threadId;
  const DeleteConversation(this.threadId);
  @override
  List<Object?> get props => [threadId];
}

class SelectSim extends ConversationEvent {
  final int simId;
  const SelectSim(this.simId);
  @override
  List<Object?> get props => [simId];
}

// ── States ───────────────────────────────────────────────────────────────────

abstract class ConversationState extends Equatable {
  const ConversationState();
  @override
  List<Object?> get props => [];
}

class ConversationInitial extends ConversationState {}

class ConversationLoading extends ConversationState {}

class ConversationLoaded extends ConversationState {
  final List<SmsMessage> messages;
  final int threadId;
  final String address;
  final String? contactName;
  final String? contactPhotoUri;
  final bool hasMore;
  final bool isLoadingMore;
  final bool isSending;
  final Set<int> selectedIds;
  final bool isSearchActive;
  final String searchQuery;
  final List<int> searchMatchIds;
  final int activeSearchMatchIndex;
  final int? selectedSimId;
  final int? highlightMessageId;
  final int? scrollToMessageId;
  final Set<int> alreadyReadIds;
  final List<Map<String, dynamic>> simInfoList;

  const ConversationLoaded({
    required this.messages,
    required this.threadId,
    required this.address,
    this.contactName,
    this.contactPhotoUri,
    this.hasMore = true,
    this.isLoadingMore = false,
    this.isSending = false,
    this.selectedIds = const {},
    this.isSearchActive = false,
    this.searchQuery = '',
    this.searchMatchIds = const [],
    this.activeSearchMatchIndex = 0,
    this.selectedSimId,
    this.highlightMessageId,
    this.scrollToMessageId,
    this.alreadyReadIds = const {},
    this.simInfoList = const [],
  });

  List<SmsMessage> get displayMessages => messages;

  int? get activeSearchMatchId =>
      (searchMatchIds.isNotEmpty &&
          activeSearchMatchIndex >= 0 &&
          activeSearchMatchIndex < searchMatchIds.length)
      ? searchMatchIds[activeSearchMatchIndex]
      : null;

  int get unreadBelow => messages.where((m) => !m.read && !m.isOutgoing).length;

  ConversationLoaded copyWith({
    List<SmsMessage>? messages,
    bool? hasMore,
    bool? isLoadingMore,
    bool? isSending,
    Set<int>? selectedIds,
    bool? isSearchActive,
    String? searchQuery,
    List<int>? searchMatchIds,
    int? activeSearchMatchIndex,
    int? selectedSimId,
    int? highlightMessageId,
    int? scrollToMessageId,
    bool clearHighlight = false,
    Set<int>? alreadyReadIds,
    List<Map<String, dynamic>>? simInfoList,
    String? contactName,
    String? contactPhotoUri,
  }) {
    return ConversationLoaded(
      messages: messages ?? this.messages,
      threadId: threadId,
      address: address,
      contactName: contactName ?? this.contactName,
      contactPhotoUri: contactPhotoUri ?? this.contactPhotoUri,
      hasMore: hasMore ?? this.hasMore,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isSending: isSending ?? this.isSending,
      selectedIds: selectedIds ?? this.selectedIds,
      isSearchActive: isSearchActive ?? this.isSearchActive,
      searchQuery: searchQuery ?? this.searchQuery,
      searchMatchIds: searchMatchIds ?? this.searchMatchIds,
      activeSearchMatchIndex:
          activeSearchMatchIndex ?? this.activeSearchMatchIndex,
      selectedSimId: selectedSimId ?? this.selectedSimId,
      highlightMessageId: clearHighlight
          ? null
          : (highlightMessageId ?? this.highlightMessageId),
      scrollToMessageId: clearHighlight
          ? null
          : (scrollToMessageId ?? this.scrollToMessageId),
      alreadyReadIds: alreadyReadIds ?? this.alreadyReadIds,
      simInfoList: simInfoList ?? this.simInfoList,
    );
  }

  @override
  List<Object?> get props => [
    messages,
    threadId,
    address,
    contactName,
    contactPhotoUri,
    hasMore,
    isLoadingMore,
    isSending,
    selectedIds,
    isSearchActive,
    searchQuery,
    searchMatchIds,
    activeSearchMatchIndex,
    selectedSimId,
    highlightMessageId,
    scrollToMessageId,
    alreadyReadIds,
    simInfoList,
  ];
}

class ConversationError extends ConversationState {
  final String message;
  const ConversationError(this.message);
  @override
  List<Object?> get props => [message];
}

// ── BLoC ─────────────────────────────────────────────────────────────────────

class ConversationBloc extends Bloc<ConversationEvent, ConversationState> {
  final SmsRepository repository;
  StreamSubscription? _incomingSubscription;
  StreamSubscription? _systemChangesSubscription;
  DateTime? _lastSystemChange;

  static const _pageSize = 50;

  ConversationBloc({required this.repository}) : super(ConversationInitial()) {
    on<LoadMessages>(_onLoadMessages);
    on<LoadMoreMessages>(_onLoadMoreMessages);
    on<SendMessage>(_onSendMessage);
    on<SendMms>(_onSendMms);
    on<RetryMmsDownload>(_onRetryMmsDownload);
    on<DeleteMessage>(_onDeleteMessage);
    on<DeleteConversation>(_onDeleteConversation);
    on<ToggleStarMessage>(_onToggleStar);
    on<SelectMessage>(_onSelectMessage);
    on<ClearSelection>(_onClearSelection);
    on<SearchMessages>(_onSearch);
    on<StepSearchMatch>(_onStepSearchMatch);
    on<ClearSearch>(_onClearSearch);
    on<MarkVisibleAsRead>(_onMarkVisibleAsRead);
    on<IncomingMessageReceived>(_onIncomingMessage);
    on<SystemMessagesChanged>(_onSystemMessagesChanged);
    on<SelectSim>(_onSelectSim);

    _systemChangesSubscription = repository.systemSmsChanges.listen((_) {
      add(const SystemMessagesChanged());
    }, onError: (_) {});
  }

  // ── Load initial page ──────────────────────────────────────────────────

  Future<void> _onLoadMessages(
    LoadMessages event,
    Emitter<ConversationState> emit,
  ) async {
    emit(ConversationLoading());

    String address = event.address;
    String? contactName;
    String? contactPhotoUri;

    // If navigated via deep link or missing contact details, fetch from DB
    final thread = await repository.getThreadById(event.threadId);
    if (thread != null) {
      if (address.isEmpty) address = thread.address;
      contactName = thread.contactName;
      contactPhotoUri = thread.contactPhotoUri;
    }

    // Subscribe to incoming stream for this conversation
    await _incomingSubscription?.cancel();
    _incomingSubscription = repository.incomingSmsStream.listen((data) {
      final addr = data['address'] as String? ?? '';
      final incomingThreadId = (data['threadId'] as num?)?.toInt();
      if (incomingThreadId == event.threadId ||
          address.isEmpty ||
          _addressesMatch(addr, address)) {
        add(IncomingMessageReceived(data));
      }
    }, onError: (_) {});

    try {
      final hasExplicitTarget =
          event.highlightMessageId != null || event.targetDate != null;
      final limit = hasExplicitTarget
          ? 5000
          : (thread != null && thread.unreadCount > 0)
          ? (thread.unreadCount + 20).clamp(_pageSize, 5000)
          : _pageSize;

      final cached = await repository.getMessages(
        event.threadId,
        limit: limit,
        offset: 0,
      );

      var (effectiveHighlightId, effectiveScrollId) = _resolveTargetIds(
        cached,
        event,
      );

      // Fetch SIM info early so both cache and fresh emissions have the same ComposeBar height
      final simInfoList = await repository.getSimInfo();
      int? defaultSimId;
      if (simInfoList.isNotEmpty) {
        final defaultSim = simInfoList.cast<Map<String, dynamic>>().firstWhere(
          (sim) => sim['isDefault'] == true,
          orElse: () => simInfoList.first,
        );
        defaultSimId = defaultSim['subscriptionId'] as int?;
      }

      emit(
        ConversationLoaded(
          messages: cached,
          threadId: event.threadId,
          address: address,
          contactName: contactName,
          contactPhotoUri: contactPhotoUri,
          hasMore: cached.length >= limit,
          simInfoList: simInfoList,
          selectedSimId: defaultSimId,
          highlightMessageId: effectiveHighlightId,
          scrollToMessageId: effectiveScrollId,
        ),
      );

      // Background-refresh from native
      final fresh = await repository.getMessages(
        event.threadId,
        limit: limit,
        offset: 0,
        forceSync: true,
      );

      // If cache was empty or stale, resolve target from fresh native messages
      if (effectiveScrollId == null) {
        (effectiveHighlightId, effectiveScrollId) = _resolveTargetIds(
          fresh,
          event,
        );
      }

      if (!isClosed) {
        emit(
          ConversationLoaded(
            messages: fresh,
            threadId: event.threadId,
            address: address,
            contactName: contactName,
            contactPhotoUri: contactPhotoUri,
            hasMore: fresh.length >= limit,
            simInfoList: simInfoList,
            selectedSimId: defaultSimId,
            highlightMessageId: effectiveHighlightId,
            scrollToMessageId: effectiveScrollId,
          ),
        );
      }
    } catch (e) {
      emit(ConversationError('Failed to load: $e'));
    }
  }

  /// Finds the oldest unread incoming message ID in a DESC-sorted list.
  static int? findFirstUnreadMessageId(List<SmsMessage> messages) {
    for (int i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (!m.read && !m.isOutgoing) return m.id;
    }
    return null;
  }

  (int?, int?) _resolveTargetIds(
    List<SmsMessage> messages,
    LoadMessages event,
  ) {
    if (event.highlightMessageId != null) {
      return (event.highlightMessageId, event.highlightMessageId);
    }
    if (event.targetDate != null) {
      for (final m in messages) {
        if (m.date == event.targetDate) {
          return (m.id, m.id);
        }
      }
      return (null, null);
    }
    final firstUnreadId = findFirstUnreadMessageId(messages);
    return (firstUnreadId, firstUnreadId);
  }

  // ── Load older messages (scroll up) ───────────────────────────────────

  Future<void> _onLoadMoreMessages(
    LoadMoreMessages event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;
    if (current.isLoadingMore || !current.hasMore) return;

    emit(current.copyWith(isLoadingMore: true));

    try {
      final offset = current.messages.length;
      final older = await repository.getMessages(
        event.threadId,
        limit: _pageSize,
        offset: offset,
        forceSync: true,
      );

      // older messages come from DB in DESC order (newest-of-batch first).
      // current.messages is also DESC (newest first).
      // To keep DESC: put current (newer) first, then older at the end.
      // De-dupe by id in case of overlap.
      final existingIds = current.messages.map((m) => m.id).toSet();
      final newOlder = older.where((m) => !existingIds.contains(m.id)).toList();
      final merged = [...current.messages, ...newOlder];

      emit(
        current.copyWith(
          messages: merged,
          hasMore: older.length >= _pageSize,
          isLoadingMore: false,
        ),
      );
    } catch (_) {
      emit(current.copyWith(isLoadingMore: false));
    }
  }

  // ── Send message ───────────────────────────────────────────────────────

  Future<void> _onSendMessage(
    SendMessage event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    emit(current.copyWith(isSending: true));

    try {
      final success = await repository.sendSms(
        event.threadId,
        event.address,
        event.body,
        subscriptionId: current.selectedSimId,
      );

      if (success) {
        // Reload from local DB — repository.sendSms did the optimistic insert.
        // The background native broadcast will later trigger SystemMessagesChanged to update to Sent status.
        final fresh = await repository.getMessages(
          event.threadId,
          limit: _pageSize,
          offset: 0,
          forceSync: false,
        );
        final merged = _mergeMessages(current.messages, fresh);
        if (!isClosed) {
          emit(current.copyWith(messages: merged, isSending: false));
        }
      } else {
        // Native send failed before queueing — reload from DB
        final fresh = await repository.getMessages(
          event.threadId,
          limit: _pageSize,
          offset: 0,
          forceSync: false,
        );
        final merged = _mergeMessages(current.messages, fresh);
        if (!isClosed) {
          emit(current.copyWith(messages: merged, isSending: false));
        }
      }
    } catch (_) {
      if (!isClosed) emit(current.copyWith(isSending: false));
    }
  }

  Future<void> _onSendMms(
    SendMms event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    emit(current.copyWith(isSending: true));

    try {
      await repository.sendMms(
        event.threadId,
        event.addresses,
        event.body,
        event.attachmentPaths,
        subscriptionId: current.selectedSimId,
      );
      final fresh = await repository.getMessages(
        event.threadId,
        limit: _pageSize,
        offset: 0,
        forceSync: true,
      );
      final merged = _mergeMessages(current.messages, fresh);
      if (!isClosed) {
        emit(current.copyWith(messages: merged, isSending: false));
      }
    } catch (e) {
      if (!isClosed) {
        emit(ConversationError('MMS failed: $e'));
        emit(current.copyWith(isSending: false));
      }
    }
  }

  Future<void> _onRetryMmsDownload(
    RetryMmsDownload event,
    Emitter<ConversationState> emit,
  ) async {
    await repository.retryMmsDownload(event.messageId);
  }

  // ── Delete ─────────────────────────────────────────────────────────────

  Future<void> _onDeleteMessage(
    DeleteMessage event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    await repository.deleteMessageById(event.messageId);
    emit(
      current.copyWith(
        messages: current.messages
            .where((m) => m.id != event.messageId)
            .toList(),
      ),
    );
  }

  Future<void> _onDeleteConversation(
    DeleteConversation event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    try {
      await repository.deleteThread(current.threadId);
      // We don't emit a new state here; UI will pop itself
    } catch (e) {
      emit(ConversationError('Failed to delete conversation: $e'));
      emit(current);
    }
  }

  // ── Star / Bookmark ────────────────────────────────────────────────────

  Future<void> _onToggleStar(
    ToggleStarMessage event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    final toggled = !event.message.isStarred;
    await repository.setMessageStarred(event.message.id, starred: toggled);

    emit(
      current.copyWith(
        messages: current.messages
            .map(
              (m) =>
                  m.id == event.message.id ? m.copyWith(isStarred: toggled) : m,
            )
            .toList(),
      ),
    );
  }

  // ── Multi-select ───────────────────────────────────────────────────────

  void _onSelectMessage(SelectMessage event, Emitter<ConversationState> emit) {
    final current = state;
    if (current is! ConversationLoaded) return;
    final ids = Set<int>.from(current.selectedIds);
    if (ids.contains(event.messageId)) {
      ids.remove(event.messageId);
    } else {
      ids.add(event.messageId);
    }
    emit(current.copyWith(selectedIds: ids));
  }

  void _onClearSelection(
    ClearSelection event,
    Emitter<ConversationState> emit,
  ) {
    final current = state;
    if (current is! ConversationLoaded) return;
    emit(current.copyWith(selectedIds: {}));
  }

  // ── Search ─────────────────────────────────────────────────────────────

  int _searchRequestCounter = 0;

  Future<void> _onSearch(
    SearchMessages event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    final reqId = ++_searchRequestCounter;
    final trimmed = event.query.trim();
    if (trimmed.isEmpty) {
      emit(
        current.copyWith(
          searchQuery: '',
          searchMatchIds: const [],
          activeSearchMatchIndex: 0,
          clearHighlight: true,
        ),
      );
      return;
    }

    final qLower = trimmed.toLowerCase();
    final dbMatchIds = await repository.searchMessageIdsInThread(
      current.threadId,
      trimmed,
    );
    if (reqId != _searchRequestCounter || isClosed) return;

    final latestState = state;
    if (latestState is! ConversationLoaded) return;

    // Include any in-memory messages not yet indexed in SQLite
    final combinedIds = <int>[];
    final seen = <int>{};
    for (final m in latestState.messages) {
      final matchesBody = m.body.toLowerCase().contains(qLower);
      final matchesSubject =
          m.subject != null && m.subject!.toLowerCase().contains(qLower);
      if ((matchesBody || matchesSubject) && seen.add(m.id)) {
        combinedIds.add(m.id);
      }
    }
    for (final id in dbMatchIds) {
      if (seen.add(id)) combinedIds.add(id);
    }

    var updatedMessages = latestState.messages;
    var hasMore = latestState.hasMore;
    final firstTarget = combinedIds.isNotEmpty ? combinedIds.first : null;
    if (firstTarget != null &&
        !updatedMessages.any((m) => m.id == firstTarget)) {
      updatedMessages = await repository.getMessages(
        latestState.threadId,
        limit: 5000,
        offset: 0,
        forceSync: true,
      );
      if (reqId != _searchRequestCounter || isClosed) return;
      hasMore = updatedMessages.length >= 5000;
    }

    emit(
      latestState.copyWith(
        messages: updatedMessages,
        hasMore: hasMore,
        searchQuery: trimmed,
        searchMatchIds: combinedIds,
        activeSearchMatchIndex: 0,
        highlightMessageId: firstTarget,
        scrollToMessageId: firstTarget,
        clearHighlight: firstTarget == null,
      ),
    );
  }

  Future<void> _onStepSearchMatch(
    StepSearchMatch event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;
    final count = current.searchMatchIds.length;
    if (count == 0) return;

    final nextIndex =
        ((current.activeSearchMatchIndex + event.delta) % count + count) %
        count;
    final targetId = current.searchMatchIds[nextIndex];

    var updatedMessages = current.messages;
    var hasMore = current.hasMore;
    if (!updatedMessages.any((m) => m.id == targetId)) {
      updatedMessages = await repository.getMessages(
        current.threadId,
        limit: 5000,
        offset: 0,
        forceSync: true,
      );
      if (isClosed) return;
      hasMore = updatedMessages.length >= 5000;
    }

    emit(
      current.copyWith(
        messages: updatedMessages,
        hasMore: hasMore,
        activeSearchMatchIndex: nextIndex,
        highlightMessageId: targetId,
        scrollToMessageId: targetId,
      ),
    );
  }

  void _onClearSearch(ClearSearch event, Emitter<ConversationState> emit) {
    _searchRequestCounter++;
    final current = state;
    if (current is! ConversationLoaded) return;
    emit(
      current.copyWith(
        searchQuery: '',
        searchMatchIds: const [],
        activeSearchMatchIndex: 0,
        clearHighlight: true,
      ),
    );
  }

  // ── Mark visible messages as read ──────────────────────────────────────

  Future<void> _onMarkVisibleAsRead(
    MarkVisibleAsRead event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    // Only mark IDs we haven't marked yet
    final newToMark = event.messageIds
        .where((id) => !current.alreadyReadIds.contains(id))
        .toList();
    if (newToMark.isEmpty) return;

    final updatedReadIds = Set<int>.from(current.alreadyReadIds)
      ..addAll(newToMark);

    // Mark in Telephony provider (debounced — done as one call)
    await repository.markThreadAsRead(event.threadId);

    // Update local state
    final updatedMessages = current.messages.map((m) {
      return newToMark.contains(m.id) ? m.copyWith(read: true) : m;
    }).toList();

    emit(
      current.copyWith(
        messages: updatedMessages,
        alreadyReadIds: updatedReadIds,
      ),
    );
  }

  // ── Real-time incoming SMS ─────────────────────────────────────────────

  Future<void> _onIncomingMessage(
    IncomingMessageReceived event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    // Re-fetch latest page to get the proper message ID from Telephony
    final fresh = await repository.getMessages(
      current.threadId,
      limit: _pageSize,
      offset: 0,
      forceSync: true,
    );
    final merged = _mergeMessages(current.messages, fresh);

    if (!isClosed) {
      emit(current.copyWith(messages: merged));
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────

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

  /// Merges a fresh page of newest messages with the currently loaded older messages.
  /// Returns DESC order (newest first) for reverse:true ListView.
  List<SmsMessage> _mergeMessages(
    List<SmsMessage> currentList,
    List<SmsMessage> freshNewestList,
  ) {
    final freshIds = freshNewestList.map((m) => m.id).toSet();
    final olderKeep = currentList
        .where((m) => !freshIds.contains(m.id))
        .toList();
    // DESC: fresh (newer) first, then older kept at end
    return [...freshNewestList, ...olderKeep];
  }

  // ── Database System Changes ────────────────────────────────────────────

  void _onSelectSim(SelectSim event, Emitter<ConversationState> emit) {
    final current = state;
    if (current is ConversationLoaded) {
      emit(current.copyWith(selectedSimId: event.simId));
    }
  }

  Future<void> _onSystemMessagesChanged(
    SystemMessagesChanged event,
    Emitter<ConversationState> emit,
  ) async {
    final current = state;
    if (current is! ConversationLoaded) return;

    // Debounce rapid system changes
    final now = DateTime.now();
    if (_lastSystemChange != null &&
        now.difference(_lastSystemChange!).inMilliseconds < 500) {
      return;
    }
    _lastSystemChange = now;

    try {
      // Small delay to allow any local SQLite writes to settle, although NativeSmsService
      // systemSmsChanges actually fires from Android content observer.
      await Future.delayed(const Duration(milliseconds: 300));

      // Fetch latest messages from Native to get external changes
      final fresh = await repository.getMessages(
        current.threadId,
        limit: _pageSize,
        offset: 0,
        forceSync: true,
      );
      final merged = _mergeMessages(current.messages, fresh);

      if (!isClosed) {
        emit(current.copyWith(messages: merged));
      }
    } catch (_) {}
  }

  @override
  Future<void> close() {
    _systemChangesSubscription?.cancel();
    _incomingSubscription?.cancel();
    return super.close();
  }
}
