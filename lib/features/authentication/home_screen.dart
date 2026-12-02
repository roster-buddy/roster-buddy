import '../pay/pay_page.dart';
import '../annual_leave/advance_leave_email.dart';
import '../upload/depot_documents_page.dart';
import '../upload/base_roster_activation_page.dart';
import '../upload/base_roster_setup_service.dart';
import '../upload/storage_service.dart';
import '../notifications/shift_reminder_link.dart';
import '../../core/widgets/top_notice_banner.dart';
import '../../core/widgets/day_details_panel.dart';
import '../../core/widgets/personal_day_note_section.dart';
import '../../core/services/personal_day_note_service.dart';
import 'package:flutter/services.dart';
import '../upload/roster_updates_section.dart';
import '../smart_scan/scan_duty_editor.dart';
import '../upload/roster_update_card.dart';
import '../upload/day_document_links.dart';
import '../upload/document_opener.dart';
import '../upload/job_card_viewer.dart';
import '../../core/services/roster_update_service.dart';
import '../roster/roster_job_summary.dart';
import 'sign_out.dart';
import 'access_pending_screen.dart';
import 'app_access_service.dart';
import '../upload/upload_source_picker.dart';
import '../../core/services/driver_email_identity.dart';
import '../../core/formatters/roster_date_format.dart';
import 'dart:async';
import '../../core/services/duty_history_service.dart';
import 'package:flutter/cupertino.dart';
import '../../core/services/rest_day_move.dart';
import 'package:flutter/material.dart';
import '../../core/widgets/roster_decision_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/annual_leave_block_override.dart';
import '../../core/models/annual_leave_block_pending_action.dart';
import '../../core/models/annual_leave_request.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/models/roster_source.dart';
import '../../core/services/annual_leave_block_pending_action_service.dart';
import '../../core/services/annual_leave_block_service.dart';
import '../../core/services/annual_leave_service.dart';
import '../../core/services/floating_leave_cancellation.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/services/hidden_18_service.dart';
import '../../core/services/job_card_service.dart';
import '../../core/services/manual_duty_service.dart';
import '../../core/services/sunday_availability_service.dart';
import '../../core/services/shift_swap_service.dart';
import '../upload/upload_service.dart';
import '../smart_scan/scan_review_page.dart';
import '../settings/settings_page.dart';

const _rdwRequestType = 'TYPE=Rest day work request';

bool _isRdwRequest(ShiftSwap request) =>
    request.notes?.split('\n').first == _rdwRequestType;

Future<void> _updateRdwRequestStatus(DateTime date, String status) async {
  final client = Supabase.instance.client;
  final user = client.auth.currentUser;
  if (user == null) throw StateError('Sign in to update RDW requests.');

  final dateKey = DateTime(date.year, date.month, date.day)
      .toIso8601String()
      .split('T')
      .first;
  await client.from('shift_swaps')
      .update({'status': status})
      .eq('user_id', user.id)
      .eq('original_date', dateKey)
      .eq('status', 'pending')
      .like('notes', '$_rdwRequestType\n%');
}

Future<void> _completeRdwRequest(DateTime date) async {
  try {
    await _updateRdwRequestStatus(date, 'approved');
  } catch (_) {
    // The allocated duty has already been saved.
  }
}

Future<bool> _removeRdwRequest(BuildContext context, DateTime date) async {
  final confirmed = await showRosterDecisionSheet<bool>(
    context: context,
    builder: (dialogContext) => RosterDecisionSheet(
      title: const Text('Remove RDW request?'),
      content: Text(
        'Remove the pending request for ${displayDate(date)} from Roster Buddy. '
        'If you already emailed Rosters, contact them to withdraw it.',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Keep request'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Remove request'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  await _updateRdwRequestStatus(date, 'cancelled');
  return true;
}

Uri _rosterBuddyMailUri({required String subject, required String body}) {
  return Uri.parse(
    'mailto:drivers.rosters@wmtrains.co.uk'
    '?subject=${Uri.encodeComponent(subject)}'
    '&body=${Uri.encodeComponent(body)}',
  );
}

Future<bool> _openAnnualLeaveRequestCancellationEmail({
  required String dateLabel,
}) async {
  final SupabaseClient supabase = Supabase.instance.client;
  final User? user = supabase.auth.currentUser;

  String depot = '';
  String payrollNumber = '';

  if (user != null) {
    final Map<String, dynamic>? profile = await supabase
        .from('driver_profiles')
        .select('display_name, depot, payroll_number')
        .eq('user_id', user.id)
        .maybeSingle();

    final Map<String, dynamic> metadata =
        user.userMetadata ?? <String, dynamic>{};


    depot = (profile?['depot'] ?? metadata['depot'] ?? '').toString().trim();

    payrollNumber =
        (profile?['payroll_number'] ?? metadata['payroll_number'] ?? '')
            .toString()
            .trim();
  }

  final List<String> signature = <String>[
          await driverNumberEmailLine(),
    if (payrollNumber.isNotEmpty) 'Payroll Number: $payrollNumber',
    if (depot.isNotEmpty) depot,
  ];

  final String subject = 'Annual Leave Request Cancellation - $dateLabel';

  final String body =
      'Please can I cancel my floating annual leave request for:\n\n'
      '$dateLabel\n\n'
      '${signature.isEmpty ? '' : '\n${signature.join('\n')}'}';

  return launchUrl(
    _rosterBuddyMailUri(subject: subject, body: body),
    mode: LaunchMode.platformDefault,
    webOnlyWindowName: '_self',
  );
}

String _openJobCardLabel(JobCardMatch match) {
  final plan = match.jobCard.planType.name;
  return plan == 'unknown'
      ? 'Open Job Card'
      : 'Open ${plan.toUpperCase()} Job Card';
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    this.showDepotDocuments = false,
    this.showPendingActions = false,
    super.key,
  });

  final bool showDepotDocuments;
  final bool showPendingActions;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const Color navy = Color(0xFF102A43);
  static const Color railwayBlue = Color(0xFF1769AA);
  static const Color background = Color(0xFFF4F7FA);

  int _selectedIndex = 0;
  bool _annualLeaveFromSettings = false;
  final TopNoticeBanner _rosterBanner = TopNoticeBanner();
  int _dashboardRefreshVersion = 0;
  int _pendingActionCount = 0;
  Timer? _rosterNoticeTimer;
  bool _checkingNotices = false;
  DateTime? _lastRosterNotice;
  bool _noticesInitialised = false;

  final GlobalKey<_CalendarPageState> _calendarKey =
      GlobalKey<_CalendarPageState>();

  DateTime? _calendarRequestedDate;
  _CalendarDayAction? _calendarRequestedAction;
  int _calendarRequestVersion = 0;

  @override
  void initState() {
    super.initState();
    _refreshPendingActionCount();
    final reminderDate = shiftReminderDate(Uri.base);
    if (reminderDate != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _selectedIndex = 1);
        _openCalendarAction(reminderDate, _CalendarDayAction.viewDay);
      });
    } else if (Uri.base.queryParameters['notifications'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _openPendingActions(); });
    }
    if (widget.showDepotDocuments) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openDepotDocuments();
      });
    }
    if (widget.showPendingActions) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPendingActions();
      });
    }
    _rosterNoticeTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshPendingActionCount());
  }

  @override
  void dispose() {
    _rosterNoticeTimer?.cancel();
    _rosterBanner.dismiss();
    super.dispose();
  }

  Future<void> _refreshPendingActionCount() async {
    if (_checkingNotices) return;
    _checkingNotices = true;
    try {
      final SupabaseClient supabase = Supabase.instance.client;
      final User? user = supabase.auth.currentUser;

      if (user == null) {
        return;
      }

      final accessStatus = await const AppAccessService().currentStatus();
      if (!mounted) return;
      if (accessStatus == AppAccessStatus.renewalRequired) {
        Navigator.of(context).pushAndRemoveUntil<void>(
          MaterialPageRoute(builder: (_) => AccessPendingScreen(status: accessStatus)),
          (_) => false,
        );
        return;
      }

      final Map<String, dynamic>? profile = await supabase
          .from('driver_profiles')
          .select('pending_actions_last_seen_at')
          .eq('user_id', user.id)
          .maybeSingle();

      final DateTime? lastSeen = DateTime.tryParse(
        (profile?['pending_actions_last_seen_at'] ?? '').toString(),
      );

      dynamic floatingQuery = supabase
          .from('annual_leave_requests')
          .select('id, requested_at')
          .eq('user_id', user.id)
          .eq('request_type', 'floating')
          .inFilter('status', <String>['requested', 'abeyance']);

      dynamic blockQuery = supabase
          .from('annual_leave_block_pending_actions')
          .select('id, updated_at')
          .eq('user_id', user.id)
          .inFilter('status', <String>['awaiting_union', 'scheduled']);

      if (lastSeen != null) {
        final String cutoff = lastSeen.toUtc().toIso8601String();

        floatingQuery = floatingQuery.gt('requested_at', cutoff);
        blockQuery = blockQuery.gt('updated_at', cutoff);
      }

      dynamic cancellationQuery = supabase.from('annual_leave_requests')
          .select('id').eq('user_id', user.id)
          .eq('request_type', 'floating').eq('status', 'granted')
          .eq('cancellation_pending', true);
      if (lastSeen != null) {
        cancellationQuery = cancellationQuery.gt('updated_at', lastSeen.toUtc().toIso8601String());
      }
      final dueLeaveReminders = await _pendingActionsAnnualLeaveService.getDueAdvanceFloatingRequests();
      final List<dynamic> cancellationRows = await cancellationQuery;
      final List<dynamic> floatingRows = await floatingQuery;
      final List<dynamic> blockRows = await blockQuery;

      final List<dynamic> shiftSwapRows = await supabase
          .from('shift_swaps')
          .select('id, notes')
          .eq('user_id', user.id)
          .eq('status', 'pending');

      int newShiftSwapCount = 0;

      for (final dynamic value in shiftSwapRows) {
        if (value is! Map) {
          continue;
        }

        final String notes = (value['notes'] ?? '').toString();
        DateTime? createdAt;

        for (final String line in notes.split('\n')) {
          if (line.startsWith('CREATED_AT=')) {
            createdAt = DateTime.tryParse(
              line.substring('CREATED_AT='.length).trim(),
            );
            break;
          }
        }

        if (lastSeen == null) {
          newShiftSwapCount++;
        } else if (createdAt != null && createdAt.isAfter(lastSeen)) {
          newShiftSwapCount++;
        }
      }

      List<RosterUpdateNotice> rosterUpdates = [];
      try {
        rosterUpdates = await RosterUpdateService().load();
      } catch (_) {
        // A roster notice failure must not hide pending leave or swap actions.
      }
      PendingBaseRosterSetup? baseRosterSetup;
      try {
        baseRosterSetup = await BaseRosterSetupService().loadPending();
      } catch (_) {
        // A Base Roster setup check must not hide other pending actions.
      }
      if (mounted && rosterUpdates.isNotEmpty) {
        final latest = rosterUpdates.first.receivedAt;
        if ((!_noticesInitialised || _lastRosterNotice == null || latest.isAfter(_lastRosterNotice!))) {
          final leaveUpdate = rosterUpdates.where((notice) =>
              notice.receivedAt == latest &&
              (notice.needsInvestigation || notice.kind == 'leave_confirmed')).firstOrNull;
          _rosterBanner.show(context,
            message: leaveUpdate != null
                ? '${leaveUpdate.title}. ${leaveUpdate.needsInvestigation ? 'Open the bell to follow up.' : 'Open the bell for details.'}'
                : 'Roster update: ${rosterUpdates.length} duty record(s) received. Open the bell for details.',
            onView: _openPendingActions,
          );
        }
        _lastRosterNotice = latest;
      }
      _noticesInitialised = true;
      if (!mounted) {
        return;
      }

      setState(() {
        _pendingActionCount =
            floatingRows.length + cancellationRows.length + blockRows.length +
            newShiftSwapCount + rosterUpdates.length + dueLeaveReminders.length +
            (baseRosterSetup == null ? 0 : 1);
      });
    } catch (_) {
      // Badge loading must never prevent the main app from loading.
    } finally {
      _checkingNotices = false;
    }
  }

  Future<void> _markPendingActionsSeen() async {
    try {
      final SupabaseClient supabase = Supabase.instance.client;
      final User? user = supabase.auth.currentUser;

      if (user == null) {
        return;
      }

      final DateTime seenAt = DateTime.now().toUtc();

      await supabase
          .from('driver_profiles')
          .update(<String, dynamic>{
            'pending_actions_last_seen_at': seenAt.toIso8601String(),
          })
          .eq('user_id', user.id);

      if (!mounted) {
        return;
      }

      setState(() {
        _pendingActionCount = 0;
      });
    } catch (_) {
      // Failure to update seen state must not stop Pending Actions opening.
    }
  }

  void _openCalendarAction(DateTime date, _CalendarDayAction action) {
    final _CalendarPageState? calendarState = _calendarKey.currentState;

    if (calendarState == null) {
      setState(() {
        _calendarRequestedDate = date;
        _calendarRequestedAction = action;
        _calendarRequestVersion++;
        _selectedIndex = 1;
      });
      return;
    }

    calendarState.openExternalAction(date, action);
  }

  Future<void> _signOut() async {
    await signOutAndResetNavigation(
      context, signOut: () => Supabase.instance.client.auth.signOut(),
    );
  }

  Future<void> _navigateFromChild(int destination) async {
    if (destination == 2) {
      await _openUploadPicker();
      return;
    }

    if (!mounted) {
      return;
    }

    if (destination == 1) {
      _calendarKey.currentState?.showCurrentMonth();
    }
    setState(() {
      if (destination == 0 || destination == 1) {
        _dashboardRefreshVersion++;
      }

      _annualLeaveFromSettings = destination == 3 && _selectedIndex == 4;
      _selectedIndex = destination;
    });
  }

  Future<void> _openUploadPicker() async {
    try {
      final UploadSource? selectedSource = await chooseUploadSource(context);
      if (selectedSource == null || !mounted) return;
      final PickedUpload? picked = await UploadService.pickDocument(selectedSource);

      if (picked == null || !mounted) {
        return;
      }

      final document = await UploadService.collectPages(context, picked);
      if (document == null || !mounted) return;
      await _showSmartScanDialog(document);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Unable to open the document picker: $error')),
        );
    }
  }

  Future<void> _showSmartScanDialog(PickedUpload picked) async {
    final reviewed = await Navigator.of(context).push<ReviewedDocument>(
      MaterialPageRoute(builder: (_) => ScanReviewPage(upload: picked)),
    );
    if (reviewed == null || !mounted) return;
    final uploaded = await UploadService.uploadPickedDocument(
      context, picked,
    