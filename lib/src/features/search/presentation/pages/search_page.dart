import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sms_manager/src/core/routing/app_router.dart';
import 'package:sms_manager/src/core/utils/date_formatter.dart';
import 'package:sms_manager/src/core/widgets/smart_avatar.dart';
import 'package:sms_manager/src/features/search/presentation/bloc/search_bloc.dart';
import 'package:sms_manager/src/features/search/presentation/bloc/search_event.dart';
import 'package:sms_manager/src/features/search/presentation/bloc/search_state.dart';
import 'package:sms_manager/src/services/smart_search_service.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  static const _keyRecentSearches = 'recent_searches_v1';

  final TextEditingController _searchController = TextEditingController();
  final List<String> _selectedFilters = [];
  List<String> _recentSearches = [];
  Timer? _debounce;

  static const List<String> _filters = [
    'Unread',
    'Starred',
    'OTP',
    'Has Link',
    'Finance',
    'MMS',
  ];

  static const List<String> _exampleQueries = [
    'OTP today',
    'From HDFC',
    'Last month',
    'UPI',
    'Starred',
  ];

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadRecentSearches();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_keyRecentSearches) ?? [];
    if (mounted) {
      setState(() => _recentSearches = saved);
    }
  }

  Future<void> _saveRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return;
    final updated = [
      trimmed,
      ..._recentSearches.where((q) => q.toLowerCase() != trimmed.toLowerCase()),
    ].take(8).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyRecentSearches, updated);
    if (mounted) {
      setState(() => _recentSearches = updated);
    }
  }

  Future<void> _clearRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyRecentSearches);
    if (mounted) {
      setState(() => _recentSearches = []);
    }
  }

  void _onSearchChanged() {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _submitSearch(_searchController.text);
    });
  }

  void _submitSearch(String query, {bool saveRecent = false}) {
    final trimmed = query.trim();
    if (trimmed.isNotEmpty || _selectedFilters.isNotEmpty) {
      if (saveRecent && trimmed.isNotEmpty) {
        _saveRecentSearch(trimmed);
      }
      context.read<SearchBloc>().add(
        PerformSearch(trimmed, filters: List.from(_selectedFilters)),
      );
    } else {
      context.read<SearchBloc>().add(ClearSearch());
    }
  }

  void _applyQueryText(String query) {
    _debounce?.cancel();
    _searchController.text = query;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    _submitSearch(query, saveRecent: true);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            _buildSearchBar(context, colorScheme),
            _buildFilters(colorScheme),
            Expanded(
              child: BlocBuilder<SearchBloc, SearchState>(
                builder: (context, state) {
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _buildBodyContent(state, colorScheme, textTheme),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context, ColorScheme colorScheme) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back, color: colorScheme.onSurfaceVariant),
            onPressed: () => context.pop(),
          ),
          Expanded(
            child: TextField(
              controller: _searchController,
              autofocus: true,
              style: TextStyle(color: colorScheme.onSurface, fontSize: 16),
              decoration: InputDecoration(
                hintText: 'Name, number, "hdfc last month", "9876"...',
                hintStyle: TextStyle(
                  color: colorScheme.onSurfaceVariant.withAlpha(150),
                ),
                border: InputBorder.none,
                isDense: true,
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (q) => _submitSearch(q, saveRecent: true),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _searchController,
            builder: (context, value, child) {
              if (value.text.isNotEmpty) {
                return IconButton(
                  icon: Icon(Icons.close, color: colorScheme.onSurfaceVariant),
                  onPressed: () {
                    _searchController.clear();
                    _submitSearch('');
                  },
                );
              }
              return const SizedBox(width: 48);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFilters(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          children: _filters.map((filter) {
            final isSelected = _selectedFilters.contains(filter);
            return Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: FilterChip(
                label: Text(filter, style: const TextStyle(fontSize: 13)),
                selected: isSelected,
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _selectedFilters.add(filter);
                    } else {
                      _selectedFilters.remove(filter);
                    }
                  });
                  _submitSearch(_searchController.text);
                },
                backgroundColor: colorScheme.surface,
                selectedColor: colorScheme.primaryContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: isSelected
                        ? colorScheme.primary
                        : colorScheme.outlineVariant,
                  ),
                ),
                showCheckmark: false,
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildBodyContent(
    SearchState state,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    if (state is SearchInitial) {
      return _buildInitialDiscoveryView(colorScheme, textTheme);
    } else if (state is SearchLoading) {
      return _buildSkeletonLoader(colorScheme);
    } else if (state is SearchFailure) {
      return _buildEmptyState(
        icon: Icons.error_outline,
        message: 'Something went wrong.',
        submessage: state.message,
        colorScheme: colorScheme,
      );
    } else if (state is SearchSuccess) {
      final results = state.results;
      if (results.isEmpty) {
        return _buildEmptyState(
          icon: Icons.search_off,
          message: 'No results found',
          submessage: 'Try adjusting your search query or filters.',
          colorScheme: colorScheme,
        );
      }

      final intentPills = _buildIntentPills(state.intent, colorScheme);
      final countLabel = results.length >= 150
          ? 'Showing top 150 results'
          : '${results.length} result${results.length == 1 ? '' : 's'}';

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  countLabel,
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (intentPills.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: intentPills),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              itemCount: results.length,
              itemBuilder: (context, index) {
                final item = results[index];
                final msg = item.message;
                final thread = item.thread;

                return Card(
                  elevation: 0,
                  margin: const EdgeInsets.only(bottom: 8),
                  color: colorScheme.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: colorScheme.surfaceContainerHighest,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      if (_searchController.text.trim().isNotEmpty) {
                        _saveRecentSearch(_searchController.text);
                      }
                      AppRoutes.toConversation(
                        context,
                        thread,
                        highlightMessageId: msg.id,
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SmartAvatar(thread: thread, radius: 20),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        (thread.contactName?.isNotEmpty == true)
                                            ? thread.contactName!
                                            : msg.address,
                                        style: textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      DateFormatter.formatShortDate(msg.date),
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                _buildHighlightedSnippet(
                                  body: msg.body.isNotEmpty
                                      ? msg.body
                                      : (msg.isMms ? '[MMS]' : ''),
                                  highlights: item.highlights,
                                  textTheme: textTheme,
                                  colorScheme: colorScheme,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    }
    return const SizedBox();
  }

  List<Widget> _buildIntentPills(QueryIntent? intent, ColorScheme colorScheme) {
    if (intent == null) return const [];
    final labels = <String>[];
    if (intent.dateLabel != null) {
      labels.add('Date: ${intent.dateLabel}');
    }
    if (intent.senderHints.isNotEmpty) {
      labels.add('Sender: ${intent.senderHints.first}');
    }
    if (intent.onlyUnread) {
      labels.add('Unread');
    }
    if (intent.onlyStarred) {
      labels.add('Starred');
    }
    if (intent.notTerm != null) {
      labels.add('Exclude: ${intent.notTerm}');
    }

    return labels
        .map(
          (label) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        )
        .toList();
  }

  Widget _buildInitialDiscoveryView(
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        if (_recentSearches.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Recent searches',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              TextButton(
                onPressed: _clearRecentSearches,
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _recentSearches
                .map(
                  (q) => ActionChip(
                    avatar: const Icon(Icons.history, size: 16),
                    label: Text(q),
                    onPressed: () => _applyQueryText(q),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 24),
        ],
        Text(
          'Try searching',
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: _exampleQueries
              .map(
                (q) => ActionChip(
                  avatar: const Icon(Icons.bolt_rounded, size: 16),
                  label: Text(q),
                  onPressed: () => _applyQueryText(q),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 32),
        Center(
          child: Column(
            children: [
              Icon(
                Icons.manage_search_rounded,
                size: 56,
                color: colorScheme.primaryContainer,
              ),
              const SizedBox(height: 12),
              Text(
                'Fast on-device search',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Search by contact name, partial phone number, keywords, or dates like "last month" and "yesterday".',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Renders [body] with [highlights] bolded, centering a contextual window
  /// around the first match when the match occurs deep in a long message.
  Widget _buildHighlightedSnippet({
    required String body,
    required List<(int, int)> highlights,
    required TextTheme textTheme,
    required ColorScheme colorScheme,
  }) {
    final base = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final bold = base?.copyWith(
      fontWeight: FontWeight.bold,
      color: colorScheme.onSurface,
      backgroundColor: colorScheme.primaryContainer.withAlpha(140),
    );

    if (highlights.isEmpty) {
      return Text(
        body,
        style: base,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      );
    }

    int windowOffset = 0;
    String displayBody = body;
    final firstStart = highlights.first.$1;
    if (firstStart > 50) {
      var cut = firstStart - 30;
      final spaceIdx = body.indexOf(' ', cut);
      if (spaceIdx != -1 && spaceIdx < firstStart - 4) {
        cut = spaceIdx + 1;
      }
      windowOffset = cut;
      displayBody = body.substring(cut);
    }

    final spans = <TextSpan>[];
    if (windowOffset > 0) {
      spans.add(TextSpan(text: '…', style: base));
    }

    int cursor = 0;
    for (final (rawStart, rawEnd) in highlights) {
      final start = rawStart - windowOffset;
      final end = rawEnd - windowOffset;
      if (end <= 0) continue;
      final clampedStart = start.clamp(0, displayBody.length);
      final clampedEnd = end.clamp(0, displayBody.length);
      if (clampedStart > cursor) {
        spans.add(
          TextSpan(
            text: displayBody.substring(cursor, clampedStart),
            style: base,
          ),
        );
      }
      if (clampedEnd > clampedStart) {
        spans.add(
          TextSpan(
            text: displayBody.substring(clampedStart, clampedEnd),
            style: bold,
          ),
        );
      }
      cursor = clampedEnd;
    }
    if (cursor < displayBody.length) {
      spans.add(TextSpan(text: displayBody.substring(cursor), style: base));
    }

    return RichText(
      text: TextSpan(children: spans),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String message,
    required String submessage,
    required ColorScheme colorScheme,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 64, color: colorScheme.primaryContainer),
            const SizedBox(height: 24),
            Text(
              message,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              submessage,
              style: TextStyle(color: colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSkeletonLoader(ColorScheme colorScheme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Searching your messages...',
                style: TextStyle(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: 6,
            itemBuilder: (context, index) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12.0),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.surfaceContainerHighest,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 120,
                            height: 16,
                            color: colorScheme.surfaceContainerHighest,
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            height: 14,
                            color: colorScheme.surfaceContainerHighest,
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 200,
                            height: 14,
                            color: colorScheme.surfaceContainerHighest,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
