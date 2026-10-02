import 'package:flutter/services.dart';
import 'package:sms_manager/src/core/routing/app_router.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

class IntentService {
  static const _channel = EventChannel('sms_manager/intent');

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
              queryParameters: body != null ? {'initialBody': body} : null,
            );
            appRouter.push(uri.toString());
          } else {
            // Fallback: open compose with just the body
            final uri = Uri(
              path: AppRoutes.composePath,
              queryParameters: body != null ? {'initialBody': body} : null,
            );
            appRouter.push(uri.toString());
          }
        } else if (body != null && body.isNotEmpty) {
          // SEND intent (Share sheet) — open compose with pre-filled body
          final uri = Uri(
            path: AppRoutes.composePath,
            queryParameters: {'initialBody': body},
          );
          appRouter.push(uri.toString());
        }
      }
    });
  }
}
