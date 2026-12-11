import 'package:flutter/services.dart';
import 'package:sms_manager/src/core/routing/app_router.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

class IntentService {
  static const _channel = EventChannel('sms_manager/intent');
  static bool _isAppReady = false;
  static String? _pendingRoute;

  static void markAppReady() {
    _isAppReady = true;
    final pending = _pendingRoute;
    if (pending != null) {
      _pendingRoute = null;
      appRouter.push(pending);
    }
  }

  static void _navigateOrQueue(String route) {
    if (_isAppReady) {
      appRouter.push(route);
    } else {
      _pendingRoute = route;
    }
  }

  static void initialize() {
    _channel.receiveBroadcastStream().listen((event) async {
      if (event is Map) {
        final address = event['address'] as String?;
        final body = event['body'] as String?;

        if (address != null && address.isNotEmpty) {
          // SENDTO / VIEW intent with a phone number — open or create conversation
          final threadId = await NativeSmsService.getOrCreateThreadId(address);
          if (threadId != null) {
            final uri = Uri(
              path: AppRoutes.buildConversationPath(threadId),
              queryParameters: body != null && body.isNotEmpty
                  ? {'initialBody': body}
                  : null,
            );
            _navigateOrQueue(uri.toString());
          } else {
            // Fallback: open compose with just the body
            final uri = Uri(
              path: AppRoutes.composePath,
              queryParameters: body != null && body.isNotEmpty
                  ? {'initialBody': body}
                  : null,
            );
            _navigateOrQueue(uri.toString());
          }
        } else if (body != null && body.isNotEmpty) {
          // SEND intent (Share sheet) — open compose with pre-filled body
          final uri = Uri(
            path: AppRoutes.composePath,
            queryParameters: {'initialBody': body},
          );
          _navigateOrQueue(uri.toString());
        }
      }
    });
  }
}
