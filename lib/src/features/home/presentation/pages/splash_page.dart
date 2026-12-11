import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sms_manager/src/services/intent_service.dart';
import 'package:sms_manager/src/services/native_sms_service.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with WidgetsBindingObserver {
  static const _keyOnboardingDone = 'onboarding_completed';

  bool _isChecking = true;
  bool _isRequesting = false;
  bool _isDefaultSms = false;
  bool _smsGranted = false;
  bool _contactsGranted = false;
  bool _phoneGranted = false;
  bool _notificationGranted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkInitialState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isChecking && !_isRequesting) {
      _refreshPermissionStatuses();
    }
  }

  Future<void> _refreshPermissionStatuses() async {
    final isDefault = await NativeSmsService.isDefaultSmsApp();
    final sms = isDefault || await Permission.sms.isGranted;
    final contacts = await Permission.contacts.isGranted;
    final phone = await Permission.phone.isGranted;
    final notifications = await Permission.notification.isGranted;

    if (!mounted) return;
    setState(() {
      _isDefaultSms = isDefault;
      _smsGranted = sms;
      _contactsGranted = contacts;
      _phoneGranted = phone;
      _notificationGranted = notifications;
    });
  }

  Future<void> _checkInitialState() async {
    final prefs = await SharedPreferences.getInstance();
    final onboardingDone = prefs.getBool(_keyOnboardingDone) ?? false;

    await _refreshPermissionStatuses();
    if (!mounted) return;

    final allGranted =
        _isDefaultSms &&
        _contactsGranted &&
        _phoneGranted &&
        _notificationGranted;

    // Returning users who already completed onboarding and still have SMS access
    // proceed immediately without showing the setup screen again.
    if (allGranted || (onboardingDone && _smsGranted)) {
      _proceedToHome();
      return;
    }

    setState(() => _isChecking = false);
  }

  Future<void> _proceedToHome({bool markDone = false}) async {
    if (markDone) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyOnboardingDone, true);
    }
    if (!mounted) return;
    context.go('/home');
    IntentService.markAppReady();
  }

  Future<void> _requestDefaultSms() async {
    if (_isRequesting) return;
    setState(() => _isRequesting = true);
    try {
      await NativeSmsService.requestDefaultSmsRole();
      await _refreshPermissionStatuses();
    } finally {
      if (mounted) setState(() => _isRequesting = false);
    }
  }

  Future<void> _requestSinglePermission(Permission permission) async {
    if (_isRequesting) return;
    setState(() => _isRequesting = true);
    try {
      final status = await permission.request();
      if (status.isPermanentlyDenied && mounted) {
        await openAppSettings();
      }
      await _refreshPermissionStatuses();
    } finally {
      if (mounted) setState(() => _isRequesting = false);
    }
  }

  Future<void> _requestAllAndContinue() async {
    if (_isRequesting) return;
    setState(() => _isRequesting = true);
    try {
      if (!_isDefaultSms) {
        final gotRole = await NativeSmsService.requestDefaultSmsRole();
        if (!gotRole) {
          await Permission.sms.request();
        }
      }

      final toRequest = <Permission>[
        if (!_contactsGranted) Permission.contacts,
        if (!_phoneGranted) Permission.phone,
        if (!_notificationGranted) Permission.notification,
      ];
      if (toRequest.isNotEmpty) {
        await toRequest.request();
      }

      await _refreshPermissionStatuses();
      if (!mounted) return;

      if (_smsGranted) {
        await _proceedToHome(markDone: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'SMS access or Default SMS app role is required to read your messages.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRequesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isChecking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.asset(
                            'assets/launcher_icon.webp',
                            width: 56,
                            height: 56,
                            errorBuilder: (_, _, _) => Container(
                              width: 56,
                              height: 56,
                              color: colorScheme.primaryContainer,
                              child: Icon(
                                Icons.sms_rounded,
                                color: colorScheme.onPrimaryContainer,
                                size: 30,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Welcome to SMS Manager',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Private, on-device SMS & MMS with smart OTP & digest views.',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    Text(
                      'Permissions needed',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _PermissionTile(
                      icon: Icons.mark_chat_unread_outlined,
                      title: 'Default SMS App',
                      subtitle: 'Required to send, receive, and manage SMS & MMS reliably.',
                      isGranted: _isDefaultSms,
                      badgeText: _isDefaultSms
                          ? 'Default'
                          : (_smsGranted ? 'Read only' : 'Required'),
                      onTap: _requestDefaultSms,
                    ),
                    _PermissionTile(
                      icon: Icons.contacts_outlined,
                      title: 'Contacts',
                      subtitle: 'Shows saved contact names and photos instead of raw numbers.',
                      isGranted: _contactsGranted,
                      badgeText: _contactsGranted ? 'Granted' : 'Recommended',
                      onTap: () =>
                          _requestSinglePermission(Permission.contacts),
                    ),
                    _PermissionTile(
                      icon: Icons.sim_card_outlined,
                      title: 'Dual SIM & Phone',
                      subtitle: 'Lets you choose SIM 1 or SIM 2 when sending messages.',
                      isGranted: _phoneGranted,
                      badgeText: _phoneGranted ? 'Granted' : 'Recommended',
                      onTap: () => _requestSinglePermission(Permission.phone),
                    ),
                    _PermissionTile(
                      icon: Icons.notifications_active_outlined,
                      title: 'Notifications',
                      subtitle: 'Instant message alerts with one-tap OTP copy & inline reply.',
                      isGranted: _notificationGranted,
                      badgeText: _notificationGranted
                          ? 'Granted'
                          : 'Recommended',
                      onTap: () =>
                          _requestSinglePermission(Permission.notification),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      onPressed: _isRequesting ? null : _requestAllAndContinue,
                      child: _isRequesting
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : Text(
                              _smsGranted
                                  ? 'Continue'
                                  : 'Grant Permissions & Continue',
                            ),
                    ),
                  ),
                  if (_smsGranted) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _isRequesting
                          ? null
                          : () => _proceedToHome(markDone: true),
                      child: const Text('Skip optional permissions'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isGranted;
  final String badgeText;
  final VoidCallback onTap;

  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isGranted,
    required this.badgeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      color: isGranted
          ? colorScheme.primaryContainer.withAlpha(80)
          : colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isGranted
              ? colorScheme.primary.withAlpha(100)
              : colorScheme.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: isGranted ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: isGranted
                    ? colorScheme.primary
                    : colorScheme.surfaceContainerHighest,
                child: Icon(
                  isGranted ? Icons.check_rounded : icon,
                  size: 20,
                  color: isGranted
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isGranted
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isGranted
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
