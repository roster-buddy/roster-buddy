import '../../core/services/driver_email_identity.dart';
import '../notifications/push_notification_settings.dart';
import '../notifications/shift_reminder_preferences.dart';
import '../upload/base_roster_activation_page.dart';
import '../upload/base_roster_setup_service.dart';
import '../upload/document_opener.dart';
import '../upload/storage_service.dart' show BaseRosterActivation;
import '../../core/formatters/roster_date_format.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/annual_leave_block_service.dart';
import '../../core/services/annual_leave_service.dart';
import 'home_screen.dart';

class InitialSetupScreen extends StatefulWidget {
  const InitialSetupScreen({super.key});

  @override
  State<InitialSetupScreen> createState() => _InitialSetupScreenState();
}

class _InitialSetupScreenState extends State<InitialSetupScreen> {
  static const List<String> _supportedDepots = <String>['Wolverhampton'];
  static const Color railwayBlue = Color(0xFF1769AA);
  static const Color leaveRed = Color(0xFFC62828);

  static const int _stepCount = 4;

  final AnnualLeaveService _annualLeaveService = AnnualLeaveService();
  final AnnualLeaveBlockService _annualLeaveBlockService =
      AnnualLeaveBlockService();

  final GlobalKey<FormState> _driverFormKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _leaveFormKey = GlobalKey<FormState>();

  final TextEditingController _managerEmailController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _depotController =
      TextEditingController(text: 'Wolverhampton');
  final TextEditingController _driverNumberController = TextEditingController();
  final TextEditingController _rosterNumberController = TextEditingController();
  final TextEditingController _payrollNumberController =
      TextEditingController();
  final TextEditingController _floatingBalanceController =
      TextEditingController(text: '14');

  int _step = 0;
  bool _saving = false;
  PendingBaseRosterSetup? _setupRoster;
  BaseRosterActivation? _rosterSelection;

  int? _blockWeekIndex;
  final List<DateTime> _confirmedFloatingLeaveDates = <DateTime>[];

  bool _permanentlyUnavailableSundays = false;
  Set<int> _shiftReminderMinutes = {30};
  bool _reminderPreferencesTouched = false;

  int get _currentLeaveYear => DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _loadExistingMetadata();
    _loadSavedDriverNumber();
  }

  @override
  void dispose() {
    _managerEmailController.dispose();
    _nameController.dispose();
    _depotController.dispose();
    _driverNumberController.dispose();
    _rosterNumberController.dispose();
    _payrollNumberController.dispose();
    _floatingBalanceController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedDriverNumber() async {
    final initial = _driverNumberController.text;
    final initialRoster = _rosterNumberController.text;
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) return;
    try {
      final profile = await client.from('driver_profiles').select('driver_number, roster_number, shift_reminder_minutes').eq('user_id', user.id).maybeSingle();
      if (mounted && !_reminderPreferencesTouched && profile != null) {
        setState(() => _shiftReminderMinutes = readShiftReminderMinutes(profile['shift_reminder_minutes']));
      }
      if (mounted && _driverNumberController.text == initial && profile?['driver_number'] != null) {
        _driverNumberController.text = profile!['driver_number'].toString();
      }
      if (mounted && _rosterNumberController.text == initialRoster && profile?['roster_number'] != null) {
        _rosterNumberController.text = profile!['roster_number'].toString();
      }
    } catch (_) {
      // Existing metadata remains available if the profile cannot be loaded.
    }
  }

  void _loadExistingMetadata() {
    final User? user = Supabase.instance.client.auth.currentUser;
    final Map<String, dynamic> metadata =
        user?.userMetadata ?? <String, dynamic>{};

    _managerEmailController.text = (metadata['manager_email'] ?? '').toString();
    _nameController.text = (metadata['full_name'] ?? '').toString();
    final String savedDepot = (metadata['depot'] ?? '').toString();
    _depotController.text = _supportedDepots.contains(savedDepot)
        ? savedDepot
        : _supportedDepots.first;
    _driverNumberController.text = (metadata['driver_number'] ?? '').toString();
    _rosterNumberController.text =
        (metadata['roster_number'] ?? metadata['driver_number'] ?? '')
            .toString();
    _payrollNumberController.text = (metadata['payroll_number'] ?? '')
        .toString();

  }

  String? _requiredText(String? value, String label) {
    if ((value ?? '').trim().isEmpty) {
      return 'Enter your $label';
    }

    return null;
  }

  String? _requiredNumber(String? value, String label) {
    final String cleaned = (value ?? '').trim();

    if (cleaned.isEmpty) {
      return 'Enter your $label';
    }

    if (!RegExp(r'^[0-9]+$').hasMatch(cleaned)) {
      return '$label must contain numbers only';
    }

    return null;
  }

  String? _floatingBalanceValidator(String? value) {
    final int? balance = int.tryParse((value ?? '').trim());

    if (balance == null) {
      return 'Enter your remaining floating leave days';
    }

    if (balance < 0) {
      return 'Floating leave balance cannot be negative';
    }

    return null;
  }

  void _goBack() {
    if (_saving || _step == 0) {
      return;
    }

    setState(() {
      _step -= 1;
    });
  }

  void _continueFromDriverDetails() {
    FocusScope.of(context).unfocus();

    if (!_driverFormKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _step = 1;
    });
  }

  void _continueFromAnnualLeave() {
    FocusScope.of(context).unfocus();

    if (!_leaveFormKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _step = 2;
    });
  }

  Future<void> _continueFromWorkPreferences() async {
    if (_saving) return;
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) return;
    setState(() => _saving = true);
    try {
      // Depot document access is based on the driver's saved depot.
      await _saveSetupProfile(client, user);
      final roster = await BaseRosterSetupService(client: client).loadPending();
      if (!mounted) return;
      BaseRosterActivation? selection;
      if (roster != null) {
        selection = await Navigator.of(context).push<BaseRosterActivation>(
          MaterialPageRoute(
            builder: (_) => BaseRosterActivationPage(
              fileName: roster.fileName,
              earliestCommencement: roster.officialStartDate,
              personalSetup: true,
              initial: _setupRoster?.documentId == roster.documentId
                  ? _rosterSelection
                  : null,
              confirmLabel: 'Continue to review',
              onOpenDocument: () => openUploadedDocument(() async {
                final document = await client
                    .from('roster_documents')
                    .select('storage_path')
                    .eq('id', roster.documentId)
                    .single();
                return client.storage
                    .from('roster-documents')
                    .createSignedUrl(document['storage_path'] as String, 300);
              }),
            ),
          ),
        );
        if (!mounted || selection == null) return;
      }
      setState(() {
        _setupRoster = roster;
        _rosterSelection = selection;
        _step = 3;
      });
    } catch (_) {
      if (mounted) {
        _showMessage('Could not prepare your Base Roster. Please try again.',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveSetupProfile(SupabaseClient client, User user) async {
    await client.from('driver_profiles').upsert(<String, dynamic>{
      'user_id': user.id,
      'display_name': _nameController.text.trim(),
      'depot': _depotController.text.trim(),
      'driver_number': _driverNumberController.text.trim(),
      'roster_number': _rosterNumberController.text.trim(),
      'payroll_number': _payrollNumberController.text.trim(),
      'permanently_unavailable_sundays': _permanentlyUnavailableSundays,
      'shift_reminder_minutes': _shiftReminderMinutes.toList()..sort(),
      'setup_completed': false,
    }, onConflict: 'user_id');
  }

  Future<void> _addConfirmedFloatingLeaveDate() async {
    final DateTime today = DateUtils.dateOnly(DateTime.now());

    final DateTime? selected = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: DateTime(today.year, 1, 1),
      lastDate: DateTime(today.year + 2, 12, 31),
      selectableDayPredicate: (DateTime date) =>
          date.weekday != DateTime.sunday,
      helpText: 'Confirmed floating annual leave',
      fieldLabelText: 'Annual leave date',
    );

    if (selected == null || !mounted) {
      return;
    }

    final DateTime dateOnly = DateUtils.dateOnly(selected);

    final bool alreadyAdded = _confirmedFloatingLeaveDates.any(
      (DateTime date) => DateUtils.isSameDay(date, dateOnly),
    );

    if (alreadyAdded) {
      _showMessage('That annual leave date has already been added.');
      return;
    }

    setState(() {
      _confirmedFloatingLeaveDates.add(dateOnly);
      _confirmedFloatingLeaveDates.sort();
    });
  }

  String _formatDate(DateTime date) {
    return displayDate(date);
  }

  String _databaseDate(DateTime date) {
    final String year = date.year.toString().padLeft(4, '0');
    final String month = date.month.toString().padLeft(2, '0');
    final String day = date.day.toString().padLeft(2, '0');

    return '$year-$month-$day';
  }

  Future<void> _recordConfirmedFloatingLeave({
    required User user,
    required DateTime date,
  }) async {
    final SupabaseClient supabase = Supabase.instance.client;

    final Map<String, dynamic>? existing = await supabase
        .from('annual_leave_requests')
        .select('id, status')
        .eq('user_id', user.id)
        .eq('leave_date', _databaseDate(date))
        .eq('request_type', 'floating')
        .maybeSingle();

    if (existing != null) {
      final String status = (existing['status'] ?? '').toString();

      if (status == 'granted') {
        return;
      }

      if (status == 'requested' || status == 'abeyance') {
        await _annualLeaveService.markGranted(
          requestId: existing['id'].toString(),
        );
        return;
      }
    }

    final request = await _annualLeaveService.requestFloatingLeave(
      date: date,
      notes: 'Added during Initial Setup - already confirmed',
    );

    await _annualLeaveService.markGranted(requestId: request.id);
  }

  Future<void> _finishSetup() async {
    final SupabaseClient supabase = Supabase.instance.client;
    final User? user = supabase.auth.currentUser;

    if (user == null) {
      _showMessage('You must be signed in to complete setup.', isError: true);
      return;
    }

    final int? enteredRemainingBalance = int.tryParse(
      _floatingBalanceController.text.trim(),
    );

    if (enteredRemainingBalance == null || enteredRemainingBalance < 0) {
      setState(() {
        _step = 1;
      });

      _showMessage('Check your floating annual leave balance.', isError: true);
      return;
    }

    final String displayName = _nameController.text.trim();
    final String depot = _depotController.text.trim();
    final String driverNumber = _driverNumberController.text.trim();
    final String rosterNumber = _rosterNumberController.text.trim();
    final String payrollNumber = _payrollNumberController.text.trim();

    setState(() {
      _saving = true;
    });

    try {
      // --------------------------------------------------------
      // Profile
      // setup_completed remains false until every setup item has
      // been saved successfully.
      // --------------------------------------------------------

      await _saveSetupProfile(supabase, user);
      final roster = _setupRoster;
      final selection = _rosterSelection;
      if (roster != null && selection != null) {
        await BaseRosterSetupService(client: supabase)
            .activate(action: roster, setup: selection);
      }

      // --------------------------------------------------------
      // Account metadata
      // --------------------------------------------------------

      await supabase.auth.updateUser(
        UserAttributes(
          data: <String, dynamic>{
            'full_name': displayName,
            'depot': depot,
            'driver_number': driverNumber,
            'roster_number': rosterNumber,
            'payroll_number': payrollNumber,
            'manager_email': _managerEmailController.text.trim(),
          },
        ),
      );

      // --------------------------------------------------------
      // Current block-leave cycle
      // --------------------------------------------------------

      if (_blockWeekIndex != null) {
        await _annualLeaveBlockService.saveCycleForYear(
          leaveYear: _currentLeaveYear,
          weekIndex: _blockWeekIndex!,
          source: 'manual',
        );
      }

      // --------------------------------------------------------
      // Floating annual leave balance
      //
      // User enters the number of days they genuinely have left.
      // Confirmed dates added below become committed days, so current-year
      // confirmed dates are added to the internal starting figure. This
      // ensures the final displayed remaining balance stays exactly equal
      // to the number entered by the user.
      // --------------------------------------------------------

      final int currentYearConfirmedCount = _confirmedFloatingLeaveDates
          .where((DateTime date) => date.year == _currentLeaveYear)
          .length;

      await _annualLeaveService.saveBalanceSetup(
        leaveYear: _currentLeaveYear,
        entitlementDays: 14,
        startingBalanceDays:
            enteredRemainingBalance + currentYearConfirmedCount,
        bonusDays: 0,
        carryOverDays: 0,
        lieuDays: 0,
      );

      // --------------------------------------------------------
      // Already-confirmed floating annual leave
      // --------------------------------------------------------

      for (final DateTime date in _confirmedFloatingLeaveDates) {
        await _recordConfirmedFloatingLeave(user: user, date: date);
      }

      // --------------------------------------------------------
      // Setup is only complete after every section succeeds.
      // --------------------------------------------------------

      await supabase
          .from('driver_profiles')
          .update(<String, dynamic>{
            'setup_completed': true,
            'roster_history_start_date': DateTime.now().toIso8601String().substring(0, 10),
          })
          .eq('user_id', user.id);

      if (!mounted) {
        return;
      }

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => const HomeScreen(showPendingActions: true),
        ),
        (Route<dynamic> route) => false,
      );
    } on AnnualLeaveException catch (error) {
      if (!mounted) {
        return;
      }

      _showMessage(error.message, isError: true);
    } on AnnualLeaveBlockException catch (error) {
      if (!mounted) {
        return;
      }

      _showMessage(error.message, isError: true);
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }

      if (error.code == '23505') {
        _showMessage(
          'One of those work identifiers is already linked to another '
          'Roster Buddy account.',
          isError: true,
        );
      } else {
        _showMessage(
          'Roster Buddy could not save your setup: ${error.message}',
          isError: true,
        );
      }
    } catch (_) {
      if (!mounted) {
        return;
      }

      _showMessage(
        'Roster Buddy could not complete setup. Please try again.',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? leaveRed : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Widget _progressHeader() {
    const List<String> labels = <String>[
      'Driver',
      'Leave',
      'Preferences',
      'Review',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Step ${_step + 1} of $_stepCount • ${labels[_step]}',
          style: const TextStyle(
            color: railwayBlue,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: (_step + 1) / _stepCount,
          minHeight: 7,
          borderRadius: BorderRadius.circular(20),
        ),
      ],
    );
  }

  Widget _pageHeading(String title, String description) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: colors.onSurface,
            fontSize: 28,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          description,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _backAndContinue({
    required VoidCallback onContinue,
    String continueLabel = 'Continue',
  }) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _saving ? null : _goBack,
            child: const Text('Back'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton(
            onPressed: _saving ? null : onContinue,
            style: FilledButton.styleFrom(
              backgroundColor: railwayBlue,
              foregroundColor: Colors.white,
            ),
            child: Text(
              continueLabel,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _driverDetailsStep() {
    return Form(
      key: _driverFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pageHeading(
            'Driver details',
            'These identifiers allow Smart Scan to match you correctly '
                'across Base Rosters, amendments and Annual Leave Rosters.',
          ),
          const SizedBox(height: 26),
          TextFormField(
            controller: _nameController,
            enabled: !_saving,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Full name',
              prefixIcon: Icon(Icons.person_outline),
              border: OutlineInputBorder(),
            ),
            validator: (String? value) => _requiredText(value, 'full name'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _depotController.text,
            decoration: const InputDecoration(
              labelText: 'Depot',
              prefixIcon: Icon(Icons.location_on_outlined),
              border: OutlineInputBorder(),
            ),
            items: _supportedDepots
                .map(
                  (String depot) => DropdownMenuItem<String>(
                    value: depot,
                    child: Text(depot),
                  ),
                )
                .toList(),
            onChanged: _saving
                ? null
                : (String? value) {
                    if (value != null) {
                      setState(() => _depotController.text = value);
                    }
                  },
            validator: (String? value) => _requiredText(value, 'depot'),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _driverNumberController,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Driver Number',
              helperText: 'Used on Annual Leave Rosters and in emails.',
              prefixIcon: Icon(Icons.badge_outlined),
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                _requiredNumber(value, 'Driver Number'),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _rosterNumberController,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Roster Code',
              helperText: 'Used to find your line on the Base Roster.',
              prefixIcon: Icon(Icons.badge_outlined),
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                _requiredNumber(value, 'Roster Code'),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _payrollNumberController,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Payroll number',
              helperText:
                  'Used for 10-Day, 7-Day and 48-Hour amendment sheets.',
              prefixIcon: Icon(Icons.numbers_outlined),
              border: OutlineInputBorder(),
            ),
            validator: (String? value) =>
                _requiredNumber(value, 'payroll number'),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _managerEmailController,
            enabled: !_saving,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Manager email address',
              helperText: 'Used for manager approvals and timesheet discrepancies.',
              prefixIcon: Icon(Icons.email_outlined),
              border: OutlineInputBorder(),
            ),
            validator: managerEmailValidator,
          ),
          const SizedBox(height: 28),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _saving ? null : _continueFromDriverDetails,
              style: FilledButton.styleFrom(
                backgroundColor: railwayBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'Continue',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _annualLeaveStep() {
    return Form(
      key: _leaveFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pageHeading(
            'Annual leave setup',
            'Set your current floating-leave balance and annual leave block '
                'allocation, then add any floating dates already confirmed '
                'by Rosters or your DTCM.',
          ),
          const SizedBox(height: 24),
          TextFormField(
            controller: _floatingBalanceController,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Floating days remaining now',
              helperText: 'Enter the balance you genuinely have left today.',
              prefixIcon: Icon(Icons.flight_takeoff),
              border: OutlineInputBorder(),
            ),
            validator: _floatingBalanceValidator,
          ),
          const SizedBox(height: 18),
          DropdownButtonFormField<int?>(
            initialValue: _blockWeekIndex,
            decoration: InputDecoration(
              labelText: 'Annual leave block number',
              helperText: 'Choose your annual leave block for $_currentLeaveYear.',
              prefixIcon: const Icon(Icons.date_range_outlined),
              border: const OutlineInputBorder(),
            ),
            items: <DropdownMenuItem<int?>>[
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('I will add this later'),
              ),
              ...List<DropdownMenuItem<int?>>.generate(
                13,
                (int index) => DropdownMenuItem<int?>(
                  value: index + 1,
                  child: Text('Block ${index + 1}'),
                ),
              ),
            ],
            onChanged: _saving
                ? null
                : (int? value) {
                    setState(() {
                      _blockWeekIndex = value;
                    });
                  },
          ),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Already-confirmed floating leave',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Add floating annual leave that has already been '
                    'authorised. These dates will appear as ALD.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  if (_confirmedFloatingLeaveDates.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    ..._confirmedFloatingLeaveDates.map(
                      (DateTime date) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.check_circle_outline,
                          color: leaveRed,
                        ),
                        title: Text(_formatDate(date)),
                        trailing: IconButton(
                          tooltip: 'Remove',
                          onPressed: _saving
                              ? null
                              : () {
                                  setState(() {
                                    _confirmedFloatingLeaveDates.remove(date);
                                  });
                                },
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _addConfirmedFloatingLeaveDate,
                    icon: const Icon(Icons.add),
                    label: const Text('Add confirmed leave date'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Your entered remaining balance will remain your remaining '
                'balance after these already-confirmed dates are recorded. '
                'Roster Buddy will not deduct them twice.',
                style: TextStyle(
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          _backAndContinue(onContinue: _continueFromAnnualLeave),
        ],
      ),
    );
  }

  Widget _workPreferencesStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeading(
          'Work preferences',
          'Set your normal Sunday availability. Individual Sundays can still '
              'be changed later from the calendar.',
        ),
        const SizedBox(height: 24),
        Card(
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            value: _permanentlyUnavailableSundays,
            onChanged: _saving
                ? null
                : (bool value) {
                    setState(() {
                      _permanentlyUnavailableSundays = value;
                    });
                  },
            secondary: const Icon(
              Icons.event_busy_outlined,
              color: railwayBlue,
            ),
            title: Text(
              'Permanently unavailable Sundays',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            subtitle: const Text(
              'Switch this on if you are normally unavailable for Sunday '
              'work. You can still volunteer for an individual Sunday.',
            ),
          ),
        ),
        const SizedBox(height: 18),
        const Row(children: [NotificationSettingsIcon(), SizedBox(width: 10),
          Text('Notification settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))]),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(16),
          child: ShiftReminderPreferences(
            selected: _shiftReminderMinutes, enabled: !_saving,
            onChanged: (value) => setState(() {
              _reminderPreferencesTouched = true;
              _shiftReminderMinutes = value;
            }),
          ),
        )),
        const SizedBox(height: 12),
        const PushNotificationSettings(),
        const SizedBox(height: 28),
        _backAndContinue(onContinue: _continueFromWorkPreferences),
      ],
    );
  }

  Widget _reviewRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reviewStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeading(
          'Review your setup',
          'Check the details below. Everything can still be changed later '
              'from Settings.',
        ),
        const SizedBox(height: 22),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                _reviewRow('Name', _nameController.text.trim()),
                _reviewRow('Depot', _depotController.text.trim()),
                _reviewRow('Manager email', _managerEmailController.text.trim()),
                _reviewRow(
                  'Payroll number',
                  _payrollNumberController.text.trim(),
                ),
                _reviewRow(
                  'Roster number',
                  _rosterNumberController.text.trim(),
                ),
                _reviewRow(
                  'Driver Number',
                  _driverNumberController.text.trim(),
                ),
                const Divider(height: 24),
                _reviewRow(
                  'Base Roster',
                  _rosterSelection == null
                      ? 'No published roster to set up'
                      : 'Line ${_rosterSelection!.startWeekNumber} from '
                          '${_formatDate(_rosterSelection!.commencementDate)}',
                ),
                const Divider(height: 24),
                _reviewRow(
                  'Floating days remaining',
                  _floatingBalanceController.text.trim(),
                ),
                _reviewRow(
                  'Annual leave block number',
                  _blockWeekIndex == null
                      ? 'Add later'
                      : 'Block $_blockWeekIndex',
                ),
                _reviewRow(
                  'Confirmed floating dates',
                  '${_confirmedFloatingLeaveDates.length}',
                ),
                const Divider(height: 24),
                _reviewRow('Before book-on',
                  _shiftReminderMinutes.isEmpty ? 'No advance reminders' :
                    ((_shiftReminderMinutes.toList()..sort()).map(shiftReminderLabel).join(', '))),
                _reviewRow('After book-off', '5 minutes (always included)'),
                _reviewRow(
                  'Sunday availability',
                  _permanentlyUnavailableSundays
                      ? 'Normally unavailable'
                      : 'Normally available',
                ),
              ],
            ),
          ),
        ),
        if (_confirmedFloatingLeaveDates.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Confirmed annual leave dates',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ..._confirmedFloatingLeaveDates.map(
                    (DateTime date) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text('• ${_formatDate(date)}'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 28),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _saving ? null : _goBack,
                child: const Text('Back'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _saving ? null : _finishSetup,
                style: FilledButton.styleFrom(
                  backgroundColor: railwayBlue,
                  foregroundColor: Colors.white,
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: Text(
                  _saving ? 'Saving…' : 'Finish setup',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _currentStep() {
    switch (_step) {
      case 0:
        return _driverDetailsStep();
      case 1:
        return _annualLeaveStep();
      case 2:
        return _workPreferencesStep();
      case 3:
        return _reviewStep();
      default:
        return _driverDetailsStep();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          elevation: 0,
          title: const Text(
            'Initial Setup',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  _progressHeader(),
                  const SizedBox(height: 30),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: KeyedSubtree(
                      key: ValueKey<int>(_step),
                      child: _currentStep(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
