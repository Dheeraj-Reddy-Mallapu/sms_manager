import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:sms_manager/src/core/di/injection_container.dart';
import 'package:sms_manager/src/data/models/sms_thread.dart';
import 'package:sms_manager/src/features/conversation/presentation/bloc/conversation_bloc.dart';
import 'package:sms_manager/src/features/conversation/presentation/pages/conversation_page.dart';
import 'package:sms_manager/src/features/compose/presentation/pages/compose_page.dart';
import 'package:sms_manager/src/features/home/presentation/pages/home_page.dart';
import 'package:sms_manager/src/features/home/presentation/pages/splash_page.dart';
import 'package:sms_manager/src/features/search/presentation/pages/search_page.dart';

// ── Centralised Navigation ─────────────────────────────────────────────────
//
// All navigation in the app goes through this class. Route path strings
// live here only — no page should hardcode a route string.

class AppRoutes {
  AppRoutes._();

  // ── Route paths (internal) ─────────────────────────────────────────────

  static const home = '/home';
  static const _conversation = '/home/conversation';
  static const _compose = '/home/compose';
  static const _search = '/home/search';

  // ── Path builders (for use outside the widget tree, e.g. IntentService) ─

  /// Build the conversation path string without context.
  static String buildConversationPath(int threadId) =>
      '$_conversation/$threadId';

  /// Compose path string for use outside widget tree.
  static const composePath = _compose;

  // ── Navigation methods ─────────────────────────────────────────────────

  /// Open a conversation for [thread].
  /// Always uses push() — back button will return to the caller.
  static void toConversation(
    BuildContext context,
    SmsThread thread, {
    int? highlightMessageId,
    int? targetDate,
  }) {
    final query = <String, String>{};
    if (highlightMessageId != null) {
      query['messageId'] = highlightMessageId.toString();
    }
    if (targetDate != null) query['targetDate'] = targetDate.toString();
    if (thread.address.isNotEmpty) query['address'] = thread.address;
    if (thread.contactName != null) query['contactName'] = thread.contactName!;
    if (thread.contactPhotoUri != null) {
      query['contactPhotoUri'] = thread.contactPhotoUri!;
    }

    final uri = Uri(
      path: '$_conversation/${thread.id}',
      queryParameters: query.isEmpty ? null : query,
    );
    context.push(uri.toString());
  }

  /// Open a conversation by threadId only (e.g. from a compose flow where the
  /// SmsThread was just created and contact info is available inline).
  static void toConversationReplace(
    BuildContext context, {
    required SmsThread thread,
    String? initialBody,
  }) {
    final query = <String, String>{};
    if (thread.address.isNotEmpty) query['address'] = thread.address;
    if (thread.contactName != null) query['contactName'] = thread.contactName!;
    if (thread.contactPhotoUri != null) {
      query['contactPhotoUri'] = thread.contactPhotoUri!;
    }
    if (initialBody != null) query['initialBody'] = initialBody;

    final uri = Uri(
      path: '$_conversation/${thread.id}',
      queryParameters: query.isEmpty ? null : query,
    );
    context.pushReplacement(uri.toString());
  }

  /// Open the compose screen.
  static void toCompose(BuildContext context, {String? initialBody}) {
    final uri = Uri(
      path: _compose,
      queryParameters: initialBody != null
          ? {'initialBody': initialBody}
          : null,
    );
    context.push(uri.toString());
  }

  /// Open the search screen.
  static void toSearch(BuildContext context) {
    context.push(_search);
  }

  /// Navigate to home, clearing the entire stack.
  static void toHome(BuildContext context) {
    context.go(home);
  }
}

// ── Router ─────────────────────────────────────────────────────────────────

final appRouter = GoRouter(
  initialLocation: '/',
  debugLogDiagnostics: kDebugMode,
  onException: (context, state, router) {
    // Guard against unexpected external URI schemes (e.g. sms:, smsto:, mms:, mmsto:)
    // ever surfacing a raw GoException "Page Not Found" screen.
    router.go('/home');
  },
  routes: [
    GoRoute(path: '/', builder: (context, state) => const SplashPage()),

    GoRoute(
      path: '/home',
      builder: (context, state) => const HomePage(),
      routes: [
        GoRoute(
          path: 'conversation/:threadId',
          builder: (context, state) {
            final threadId = int.parse(state.pathParameters['threadId']!);
            final query = state.uri.queryParameters;

            final highlightMessageId = int.tryParse(query['messageId'] ?? '');
            final targetDate = int.tryParse(query['targetDate'] ?? '');
            final address = query['address'];
            final contactName = query['contactName'];
            final contactPhotoUri = query['contactPhotoUri'];
            final initialBody = query['initialBody'];

            return BlocProvider<ConversationBloc>(
              key: ValueKey('conv_${threadId}_${highlightMessageId ?? 0}'),
              create: (_) => sl<ConversationBloc>(),
              child: ConversationPage(
                threadId: threadId,
                address: address,
                contactName: contactName,
                contactPhotoUri: contactPhotoUri,
                initialBody: initialBody,
                highlightMessageId: highlightMessageId,
                targetDate: targetDate,
              ),
            );
          },
        ),
        GoRoute(
          path: 'compose',
          builder: (context, state) {
            final initialBody = state.uri.queryParameters['initialBody'];
            return ComposePage(initialBody: initialBody);
          },
        ),
        GoRoute(
          path: 'search',
          builder: (context, state) => const SearchPage(),
        ),
      ],
    ),
  ],
);
