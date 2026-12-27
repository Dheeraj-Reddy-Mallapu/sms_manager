import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        appRouter.push(pending);
      });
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
        final address = (event['address'] as String?)?.trim();
        final body = event['body'] as String?;

        if (address != null && address.isNotEmpty) {
          // Support single or comma/semicolon-separated multiple recipients
          final recipients = address
              .split(RegExp(r'[,;]'))
              .map((r) => r.trim())
              .where((r) => r.isNotEmpty)
              .toList();

          final threadId = recipients.length > 1
              ? await NativeSmsService.getOrCreateGroupThreadId(recipients)
              : await NativeSmsService.getOrCreateThreadId(recipients.first);

          if (threadId != null) {
            final queryParams = <String, String>{
              'address': recipients.join(', '),
              if (body != null && body.isNotEmpty) 'initialBody': body,
            };
            final uri = Uri(
              path: AppRoutes.buildConversationPath(threadId),
              queryParameters: queryParams,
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
