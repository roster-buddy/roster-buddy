import '../pay/pay_page.dart';
import '../annual_leave/advance_leave_email.dart';
import '../../core/app_build.dart';
import '../../core/services/roster_theme_preference.dart';
import '../notifications/shift_reminder_preferences.dart';
import '../../core/formatters/roster_date_format.dart';
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import '../../core/widgets/roster_decision_sheet.dart';
import 'package:flutter/cupertino.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/annual_leave_balance.dart';
import '../../core/models/annual_leave_block_cycle.dart';
import '../../core/models/annual_leave_block_override.dart';
import '../../core/models/annual_leave_request.dart';
import '../../core/services/annual_leave_block_pending_action_service.dart';
import '../../core/services/annual_leave_block_service.dart';
import '../../core/services/annual_leave_service.dart';
import '../../core/services/floating_leave_cancellation.dart';
import '../authentication/app_access_service.dart';
import '../upload/storage_service.dart';
import 'access_requests_page.dart';

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({
    required this.email,
    required this.onSignOut,
    this.onNavigate,
    this.onOpenNotifications,
    this.onOpenDocuments,
    super.key,
  });

  final Future<void> Function()? onOpenNotifications;
  final Future<void> Function()? onOpenDocuments;

  final String email;
  final Future<void> Function() onSignOut;
  final Future<void> Function(int destination)? onNavigate;

  @override
  State<AppSettingsPage> createState() => _AppSettingsPageState();
}

class _AppSettingsPageState extends State<AppSettingsPage> {
  static const Color navy = Color(0xFF102A43);
  static const Color railwayBlue = Color(0xFF1769AA);
  static const Color background = Color(0xFFF4F7FA);
  static const Color textGrey = Color(0xFF52667A);

  Map<String, dynamic>? _driverProfile;
  bool _loadingProfile = true;
  bool _signingOut = false;
  bool _isAccessAdministrator = false;
  DateTime? _subscriptionExpiry;

  Map<String, dynamic> get _metadata =>
      Supabase.instance.client.auth.currentUser?.userMetadata ?? {};

  @override
  void initState() {
    super.initState();
    _loadDriverProfile();
    _loadAccessAdministrator();
    _loadSubscriptionExpiry();
  }

  Future<void> _loadSubscriptionExpiry() async {
    try {
      final expiry = await const AppAccessService().subscriptionExpiry();
      if (mounted) setState(() => _subscriptionExpiry = expiry);
    } catch (_) {
      // Settings remains available if the subscription lookup fails.
    }
  }

  Future<void> _loadAccessAdministrator() async {
    try {
      final isAdministrator =
          await const AppAccessService().isAdministrator();
      if (mounted) {
        setState(() => _isAccessAdministrator = isAdministrator);
      }
    } catch (_) {
      // The administrator control stays hidden if the check is unavailable.
    }
  }

  Future<void> _loadDriverProfile() async {
    final User? user = Supabase.instance.client.auth.currentUser;

    if (user == null) {
      if (mounted) {
        setState(() {
          _driverProfile = null;
          _loadingProfile = false;
        });
      }
      return;
    }

    try {
      final Map<String, dynamic>? profile = await Supabase.instance.client
          .from('driver_profiles')
          .select('display_name, depot, driver_number, payroll_number')
          .eq('user_id', user.id)
          .maybeSingle();

      if (!mounted) {
        return;
      }

      setState(() {
        _driverProfile = profile;
        _loadingProfile = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _driverProfile = null;
        _loadingProfile = false;
      });
    }
  }

  String _profileSummary() {
    if (_loadingProfile) {
      return 'Loading driver profile...';
    }

    final String tableName = (_driverProfile?['display_name'] ?? '')
        .toString()
        .trim();

    final String tableDriverNumber = (_driverProfile?['driver_number'] ?? '')
        .toString()
        .trim();

    final String metadataName = (_metadata['full_name'] ?? '')
        .toString()
        .trim();

    final String metadataDriverNumber = (_metadata['driver_number'] ?? '')
        .toString()
        .trim();

    final String name = tableName.isNotEmpty ? tableName : metadataName;

    final String driverNumber = tableDriverNumber.isNotEmpty
        ? tableDriverNumber
        : metadataDriverNumber;

    if (name.isNotEmpty && driverNumber.isNotEmpty) {
      return '$name • Driver $driverNumber';
    }

    if (name.isNotEmpty) {
      return name;
    }

    return 'Name, depot, Driver Number and payroll number';
  }

  String _baseRosterSummary() {
    final String commencementDate =
        (_metadata['base_roster_commencement_date'] ?? '').toString();

    if (commencementDate.isNotEmpty) {
      return 'Active from ${displayStoredDate(commencementDate)}';
    }

    return 'Commencement date and mutual swap';
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not sign out. Check your connection and try again.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _openProfile() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const DriverProfilePage()));

    await _loadDriverProfile();
  }

  Future<void> _openBaseRoster() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const BaseRosterSetupPage()),
    );

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openAnnualLeave() async {
    if (widget.onNavigate != null) {
      await widget.onNavigate!(3);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnualLeaveSettingsPage(
          currentTabIndex: 4,
          onNavigate: widget.onNavigate,
        ),
      ),
    );
  }

  Future<void> _openDocuments() async {
    final openDocuments = widget.onOpenDocuments;
    if (openDocuments != null) await openDocuments();
  }

  Future<void> _openAbout() => showModalBottomSheet<void>(
    context: context, showDragHandle: true,
    builder: (_) => SafeArea(child: Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 28),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Roster Buddy', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 24, fontWeight: FontWeight.w800)),
          SizedBox(height: 8),
          Text(AppBuild.label),
          SizedBox(height: 4),
          Text(AppBuild.revision),
          SizedBox(height: 16),
          Text('Your railway roster, annual leave and duty history in one place.'),
          SizedBox(height: 12),
          Text('Use Notifications to action pending requests and Documents to open your uploaded files.'),
        ],
      ),
    )),
  );

  Future<void> _openRosterEmail() async {
    final opened = await launchUrl(
      Uri(scheme: 'mailto', path: 'drivers.rosters@wmtrains.co.uk'),
      webOnlyWindowName: '_self',
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open your email app.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: dark ? Theme.of(context).scaffoldBackgroundColor : background,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Settings',
                style: TextStyle(
                  color: dark ? Colors.white : navy,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Manage your driver details, roster setup and app preferences.',
                style: TextStyle(color: dark ? const Color(0xFFB5C2D1) : textGrey, height: 1.4),
              ),
              const SizedBox(height: 22),
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.person_outline),
                  ),
                  title: const Text(
                    'Signed in as',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(widget.email),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openProfile,
                ),
              ),
              const SizedBox(height: 22),
              const _SettingsSectionTitle(title: 'Roster Buddy setup'),
              const SizedBox(height: 10),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    if (_subscriptionExpiry case final expiry?)
                      ListTile(
                        leading: const Icon(Icons.event_outlined),
                        title: const Text('Subscription'),
                        subtitle: Text(
                          '${subscriptionDaysLeft(expiry)} days remaining · ${displayDate(expiry.toLocal())}',
                        ),
                      ),
                    if (_isAccessAdministrator) ...[
                      ListTile(
                        leading: const Icon(
                          Icons.admin_panel_settings_outlined,
                          color: railwayBlue,
                        ),
                        title: const Text('Access and subscriptions'),
                        subtitle: const Text(
                          'Review requests, suspend accounts and renew access',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => const AccessRequestsPage(),
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    ListTile(
                      leading: const Icon(
                        Icons.badge_outlined,
                        color: railwayBlue,
                      ),
                      title: const Text(
                        'My Profile',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(_profileSummary()),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openProfile,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(
                        Icons.train_outlined,
                        color: railwayBlue,
                      ),
                      title: const Text(
                        'Base Roster',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(_baseRosterSummary()),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openBaseRoster,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const _SettingsSectionTitle(title: 'Appearance'),
              const SizedBox(height: 10),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ValueListenableBuilder<ThemeMode>(
                  valueListenable: RosterThemePreference.mode,
                  builder: (context, mode, _) => Column(
                    children: [
                      RadioListTile<ThemeMode>(
                        title: const Text('Use iPhone setting'),
                        subtitle: const Text('Automatically follows your device'),
                        secondary: const Icon(Icons.brightness_auto_outlined),
                        value: ThemeMode.system,
                        groupValue: mode,
                        onChanged: (value) {
                          if (value != null) {
                            RosterThemePreference.setMode(value);
                          }
                        },
                      ),
                      const Divider(height: 1),
                      RadioListTile<ThemeMode>(
                        title: const Text('Dark mode on'),
                        secondary: const Icon(Icons.dark_mode_outlined),
                        value: ThemeMode.dark,
                        groupValue: mode,
                        onChanged: (value) {
                          if (value != null) {
                            RosterThemePreference.setMode(value);
                          }
                        },
                      ),
                      const Divider(height: 1),
                      RadioListTile<ThemeMode>(
                        title: const Text('Dark mode off'),
                        secondary: const Icon(Icons.light_mode_outlined),
                        value: ThemeMode.light,
                        groupValue: mode,
                        onChanged: (value) {
                          if (value != null) {
                            RosterThemePreference.setMode(value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const _SettingsSectionTitle(title: 'Other settings'),
              const SizedBox(height: 10),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(
                        Icons.event_available_outlined,
                        color: railwayBlue,
                      ),
                      title: const Text('Annual Leave'),
                      subtitle: const Text(
                        'Leave blocks, floating days and carry-over',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openAnnualLeave,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.payments_outlined, color: railwayBlue),
                      title: const Text('Pay Calculator'),
                      subtitle: const Text('Estimated take-home, payslips and pay settings'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => openPayCalculator(context),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const NotificationSettingsIcon(color: railwayBlue),
                      title: const Text('Notification settings'),
                      subtitle: const Text('Device notifications and shift reminders'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(builder: (_) => const ShiftReminderSettingsPage())),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.notifications_outlined, color: railwayBlue),
                      title: cons