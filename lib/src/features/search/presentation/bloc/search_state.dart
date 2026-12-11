import 'package:equatable/equatable.dart';
import 'package:sms_manager/src/data/models/sms_message.dart';
import 'package:sms_manager/src/data/models/sms_thread.dart';
import 'package:sms_manager/src/services/smart_search_service.dart';

/// A single search result — message + its parent thread + pre-computed
/// highlight spans so the UI can bold matching terms without extra work.
class SearchResultItem extends Equatable {
  final SmsMessage message;
  final SmsThread thread;

  /// Character offsets [start, end) within [message.body] that matched the query.
  /// Empty when no highlighting is available.
  final List<(int, int)> highlights;

  const SearchResultItem(
    this.message,
    this.thread, {
    this.highlights = const [],
  });

  @override
  List<Object?> get props => [message, thread, highlights];
}

abstract class SearchState extends Equatable {
  const SearchState();

  @override
  List<Object?> get props => [];
}

class SearchInitial extends SearchState {}

class SearchLoading extends SearchState {}

class SearchSuccess extends SearchState {
  final List<SearchResultItem> results;
  final String query;
  final QueryIntent? intent;

  const SearchSuccess(this.results, {this.query = '', this.intent});

  @override
  List<Object?> get props => [results, query, intent];
}

class SearchFailure extends SearchState {
  final String message;

  const SearchFailure(this.message);

  @override
  List<Object?> get props => [message];
}
