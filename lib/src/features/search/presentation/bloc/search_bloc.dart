import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:sms_manager/src/services/smart_search_service.dart';

import 'search_event.dart';
import 'search_state.dart';

class SearchBloc extends Bloc<SearchEvent, SearchState> {
  int _requestCounter = 0;

  SearchBloc() : super(SearchInitial()) {
    on<PerformSearch>(_onPerformSearch);
    on<ClearSearch>((_, emit) {
      _requestCounter++;
      emit(SearchInitial());
    });
  }

  Future<void> _onPerformSearch(
    PerformSearch event,
    Emitter<SearchState> emit,
  ) async {
    if (event.query.trim().isEmpty && event.filters.isEmpty) {
      _requestCounter++;
      emit(SearchInitial());
      return;
    }

    final requestId = ++_requestCounter;
    emit(SearchLoading());

    try {
      final intent = SmartQueryParser.parse(event.query);
      final hits = await SmartSearchService.instance.searchWithThreads(
        event.query,
        event.filters,
      );

      if (requestId != _requestCounter || isClosed) return;

      final highlightTokens = _buildHighlightTokens(intent, event.filters);
      final enriched = hits
          .map(
            (hit) => SearchResultItem(
              hit.message,
              hit.thread,
              highlights: _computeHighlights(hit.message.body, highlightTokens),
            ),
          )
          .toList();

      emit(SearchSuccess(enriched, query: event.query, intent: intent));
    } catch (e) {
      if (requestId != _requestCounter || isClosed) return;
      emit(SearchFailure(e.toString()));
    }
  }

  static Set<String> _buildHighlightTokens(
    QueryIntent intent,
    List<String> filters,
  ) {
    final tokens = <String>{
      for (final t in intent.highlightTerms) t.toLowerCase(),
    };
    if (filters.contains('OTP')) {
      tokens.addAll(['otp', 'code', 'pin']);
    }
    if (filters.contains('Finance')) {
      tokens.addAll(['rs.', 'inr', 'upi', 'debited', 'credited', 'a/c']);
    }
    if (filters.contains('Has Link')) {
      tokens.addAll(['http', 'bit.ly']);
    }
    return tokens.where((t) => t.length > 1).toSet();
  }

  /// Returns sorted, merged [start, end) character offsets within [body]
  /// for all matched query/filter terms (case-insensitive).
  static List<(int, int)> _computeHighlights(String body, Set<String> tokens) {
    if (tokens.isEmpty || body.isEmpty) return const [];
    final bodyLower = body.toLowerCase();
    final spans = <(int, int)>[];

    for (final token in tokens) {
      int start = 0;
      while (true) {
        final idx = bodyLower.indexOf(token, start);
        if (idx == -1) break;
        spans.add((idx, idx + token.length));
        start = idx + token.length;
      }
    }

    spans.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(int, int)>[];
    for (final span in spans) {
      if (merged.isEmpty || span.$1 > merged.last.$2) {
        merged.add(span);
      } else if (span.$2 > merged.last.$2) {
        merged[merged.length - 1] = (merged.last.$1, span.$2);
      }
    }
    return merged;
  }
}
