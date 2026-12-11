import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:sms_manager/src/services/intent_service.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    // Prompt for Default SMS Role (required for fetching/receiving smoothly)
    bool isDefault = await NativeSmsService.isDefaultSmsApp();
    if (!isDefault) {
      // This will now pause execution until the user accepts or dismisses the system dialog
      isDefault = await NativeSmsService.requestDefaultSmsRole();
    }

    if (mounted) {
      context.go('/home');
      IntentService.markAppReady();
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
