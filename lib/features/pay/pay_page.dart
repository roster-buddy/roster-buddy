import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/formatters/roster_date_format.dart';
import 'pay_store.dart';
import 'pay_sync.dart';
import 'overtime_timesheet_section.dart';
import 'payslip_pdf_stub.dart'
    if (dart.library.js_interop) 'payslip_pdf_web.dart';
import 'roster_pay.dart';

void openPayCalculator(BuildContext context, {PayPeriod? period}) {
  final user = Supabase.instance.client.auth.currentUser;
  if (user == null) return;
  Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => PayCalculatorPage(
        store: PayStore(user.id),
        initialPeriod: period ?? PayPeriod.containing(DateTime.now()),
      ),
    ),
  );
}

const _green = Color(0xFF268456);

class PayAccentCard extends StatelessWidget {
  const PayAccentCard({
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color = _green,
    this.splitColor,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color color;
  final Color? splitColor;

  @override
  Widget build(BuildContext context) {
    final split = splitColor;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          InkWell(onTap: onTap, onLongPress: onLongPress, child: child),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 6,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  gradient: split == null
                      ? null
                      : LinearGradient(
                          begin: Alignment.topRight,
                          end: Alignment.bottomLeft,
                          colors: [color, split],
                          stops: const [.5, .5],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Display only: keep period selection and the existing payday rollover intact.
String homePaydayLabel(PayPeriod period) {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  final payday = period.payday;
  return 'Next Pay Day ${payday.day.toString().padLeft(2, '0')} ${months[payday.month - 1]}';
}

String localPayDate(DateTime date) => date.toIso8601String().substring(0, 10);

class OfflinePayCard extends StatelessWidget {
  const OfflinePayCard(this.uid, {super.key});
  final String uid;

  @override
  Widget build(BuildContext context) => FutureBuilder<SharedPreferences>(
    future: SharedPreferences.getInstance(),
    builder: (context, snapshot) {
      final data = snapshot.data?.getStringList('pay_$uid');
      if (data == null || data.length < 5 ||
          data.first != localPayDate(PayPeriod.shownOnHome(DateTime.now()).start)) {
        return const Text('Reconnect for this pay period’s estimate.');
      }
      return Card(child: ListTile(
        leading: const Icon(Icons.payments_outlined, color: _green),
        title: Text('Estimated take-home · ${data[2]}'),
        subtitle: Text([data[1], 'Projected gross ${data[3]}', ...data.skip(5),
          'Saved ${data[4]} · excludes pending offline edits'].join('\n')),
      ));
    },
  );
}

class HomePayCard extends StatefulWidget {
  const HomePayCard({
    required this.userId,
    required this.refreshVersion,
    super.key,
  });

  final String userId;
  final int refreshVersion;

  @override
  State<HomePayCard> createState() => _HomePayCardState();
}

class _HomePayCardState extends State<HomePayCard> with WidgetsBindingObserver {
  late PayPeriod _period;
  late Future<PayEstimate?> _estimate;
  Timer? _rollover;
  Timer? _payRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PayStore.changes.addListener(_refresh);
    _load();
    _sync();
    _payRefresh = Timer.periodic(const Duration(minutes: 2), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _sync();
      }
    });
  }

  void _sync() {
    scheduleMicrotask(() {
      if (mounted) unawaited(PayStore(widget.userId).sync.refresh());
    });
  }

  void _load() {
    final now = DateTime.now();
    _period = PayPeriod.shownOnHome(now);
    final period = _period;
    final uid = widget.userId;
    _estimate = PayStore(uid).estimate(period).then((estimate) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (mounted && widget.userId == uid && period.start == _period.start) {
          final net = estimate?.projected.net;
          if (estimate != null && net != null) {
            await prefs.setStringList('pay_$uid', [
              localPayDate(period.start), homePaydayLabel(period), payMoney(net),
              payMoney(estimate.projected.gross), DateTime.now().toString().substring(0, 16),
              if (estimate.hpaNote != null) estimate.hpaNote!,
              if (estimate.plannedRestDays.isNotEmpty) 'Includes scheduled rest-day working',
            ]);
          } else {
            await prefs.remove('pay_$uid');
          }
        }
      } catch (_) { /* Live pay remains available if storage is full. */ }
      return estimate;
    });
    _scheduleRollover(now);
  }

  void _scheduleRollover(DateTime now) {
    _rollover?.cancel();
    _rollover = Timer(_period.homeRefreshDelay(now), () {
      if (!mounted) return;
      final current = DateTime.now();
      if (PayPeriod.shownOnHome(current).start != _period.start) {
        _refresh();
      } else {
        // A bounded timer check does not fetch the roster or pay again.
        _scheduleRollover(current);
      }
    });
  }

  void _refresh() {
    if (mounted) setState(_load);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
    if (state == AppLifecycleState.resumed &&
        PayPeriod.shownOnHome(DateTime.now()).start != _period.start) {
      _refresh();
    }
  }

  @override
  void didUpdateWidget(covariant HomePayCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.refreshVersion != widget.refreshVersion) {
      _load();
      _sync();
    }
  }

  @override
  void dispose() {
    _rollover?.cancel();
    _payRefresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    PayStore.changes.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PayEstimate?>(
    future: _estimate,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final estimate = data?.period.start == _period.start ? data : null;
      final net = estimate?.projected.net;
      return PayAccentCard(
        onTap: () => openPayCalculator(context, period: _period),
        child: ListTile(
          leading: const Icon(Icons.payments_outlined, color: _green),
          title: const Text('Estimated take-home'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<PayStatus>(
                valueListenable: PayStore(widget.userId).sync.status,
                builder: (context, status, _) => Text(
                  net != null ? payMoney(net)
                      : snapshot.connectionState == ConnectionState.waiting
                      ? 'Calculating…'
                      : snapshot.hasError || estimate != null
                      ? 'Estimate unavailable'
                      : switch (status) {
                          PayStatus.checking => 'Checking pay settings…',
                          PayStatus.pending => 'Pay sync pending',
                          PayStatus.conflict => 'Review pay changes',
                          PayStatus.synced => 'Set up Pay Calculator',
                        },
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              Text(
                homePaydayLabel(_period),
              ),
              if (estimate?.hpaNote != null) Text(estimate!.hpaNote!),
              if (estimate?.plannedRestDays.isNotEmpty == true)
                const Text('Includes scheduled rest-day working'),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
        ),
      );
    },
  );
}

/// Headline shows the expected payday figure, with earnings to date below.
class PayTakeHomeSummary extends StatelessWidget {
  const PayTakeHomeSummary({required this.projected, required this.toDate, super.key});

  final double? projected;
  final double? toDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PayAccentCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Projected take-home', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              projected == null
                  ? 'Unavailable for this tax code or year'
                  : payMoney(projected!),
              style: projected == null
                  ? theme.textTheme.bodyLarge
                  : theme.textTheme.headlineMedium,
            ),
            const Divider(height: 20),
            Text('Take-home pay to date', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              toDate == null ? 'Unavailable' : payMoney(toDate!),
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class PayCalculatorPage extends StatefulWidget {
  const PayCalculatorPage({
    required this.store,
    required this.initialPeriod,
    super.key,
  });
  final PayStore store;
  final PayPeriod initialPeriod;

  @override
  State<PayCalculatorPage> createState() => _PayCalculatorPageState();
}

class _PayCalculatorPageState extends State<PayCalculatorPage> {
  late PayPeriod _period = widget.initialPeriod;
  late Future<PayEstimate?> _estimate = widget.store.estimate(_period);

  @override
  void initState() {
    super.initState();
    widget.store.sync.changes.addListener(_reload);
    scheduleMicrotask(() {
      if (mounted) unawaited(widget.store.sync.refresh());
    });
  }

  void _reload() {
    if (mounted) _select(_period);
  }

  @override
  void dispose() {
    widget.store.sync.changes.removeListener(_reload);
    super.dispose();
  }

  void _select(PayPeriod period) => setState(() {
    _period = period;
    _estimate = widget.store.estimate(period);
  });

  Future<void> _settings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _PaySettingsPage(store: widget.store, period: _period),
      ),
    );
    if (mounted) _select(_period);
  }

  Future<void> _payslips() async {
    final period = await Navigator.of(context).push<PayPeriod>(
      MaterialPageRoute<PayPeriod>(
        builder: (_) => _PayslipsPage(store: widget.store, period: _period),
      ),
    );
    if (mounted && period != null) _select(period);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Pay Calculator'),
      actions: [
        IconButton(
          onPressed: _payslips,
          tooltip: 'Payslips',
          icon: const Icon(Icons.receipt_long_outlined),
        ),
        IconButton(
          onPressed: _settings,
          tooltip: 'Pay settings',
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: FutureBuilder<PayEstimate?>(
          future: _estimate,
          builder: (context, snapshot) {
            final estimate = snapshot.data;
            final loading = snapshot.connectionState == ConnectionState.waiting;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous pay period',
                        onPressed: () => _select(_period.offset(-1)),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: ListTile(
                          title: Text(
                            '${displayDate(_period.start)} – ${displayDate(_period.end)}',
                          ),
                          subtitle: Text(
                            'Payday ${displayDate(_period.payday)}',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next pay period',
                        onPressed: () => _select(_period.offset(1)),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
                _PaySyncLine(widget.store.sync),
                if (loading)
                  const LinearProgressIndicator()
                else if (snapshot.hasError)
                  ListTile(
                    title: const Text('Could not load roster for this period'),
                    trailing: TextButton(
                      onPressed: () => _select(_period),
                      child: const Text('Retry'),
                    ),
                  )
                else if (estimate == null)
                  ListTile(
                    title: const Text(
                      'Add pay settings to estimate this period',
                    ),
                    onTap: _settings,
                    trailing: const Icon(Icons.chevron_right),
                  )
                else ...[
                  PayTakeHomeSummary(
                    projected: estimate.projected.net,
                    toDate: estimate.net,
                  ),
                  Card(
                    child: Column(
                      children: [
                        _amount('Basic pay', estimate.basic),
                        if (estimate.safetyBrief != 0)
                          _amount('Driver safety brief', estimate.safetyBrief),
                        _amount(
                          'Overtime',
                          estimate.overtimePay,
                          subtitle: '${_minutes(estimate.overtimeMinutes)}'
                              '${estimate.manualOvertimeMinutes == null ? '' : ' · Edited'}',
                          onTap: () => _editOvertime(estimate),
                        ),
                        _amount(
                          'Rest-day working',
                          estimate.flatPayFor(estimate.restDays),
                          subtitle: _worked(estimate.restDays.length),
                          onTap: () => _editRestDays(estimate),
                        ),
                        if (estimate.plannedRestDays.isNotEmpty)
                          _amount(
                            'Scheduled rest-day working',
                            estimate.flatPayFor(estimate.plannedRestDays),
                            subtitle: '${estimate.plannedRestDays.length} scheduled · not yet worked',
                          ),
                        if (estimate.sundays.isNotEmpty)
                          _amount(
                            'Sunday working',
                            estimate.flatPayFor(estimate.sundays),
                            subtitle: _worked(estimate.sundays.length),
                          ),
                        if (estimate.hpa != null) _hpaLine(estimate),
                        _amount(estimate.includesHpaEstimate ? 'Gross before HPA' : 'Gross pay',
                            estimate.gross),
                        if (estimate.plannedRestDays.isNotEmpty || estimate.includesHpaEstimate) ...[
                          _amount('Projected gross pay', estimate.projected.gross),
                        ],
                      ],
                    ),
                  ),
                  if (estimate.includesHpaEstimate)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('Estimated EU holiday pay is included in the projection only. '
                          'Tap the HPA line to enter the confirmed gross amount.'),
                    ),
                  Card(
                    child: ExpansionTile(
                      title: const Text('Deductions'),
                      children: [
                        _amount('Smart Pension', estimate.pension),
                        _amount('Smart BRASS2', estimate.brass),
                        _amount('Taxable pay', estimate.taxable),
                        if (estimate.supportsNet) ...[
                          _amount('Estimated PAYE', estimate.paye),
                          _amount(
                            'Estimated National Insurance',
                            estimate.nationalInsurance,
                          ),
                        ],
                        _amount('Other deductions after tax', estimate.other),
                      ],
                    ),
                  ),
                  if (estimate.supportsNet)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'PAYE is estimated from this period’s earnings. Cumulative payroll adjustments can change the final figure.',
                      ),
                    ),
                  FilledButton(
                    onPressed: () => _showShifts(estimate),
                    child: const Text('View shift breakdown'),
                  ),
                ],
                OutlinedButton.icon(
                  icon: const Icon(Icons.rule),
                  label: const Text('Timesheet review'),
                  onPressed: () async {
                    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Timesheet review')),
                        body: ListView(padding: const EdgeInsets.all(16), children: [
                          OvertimeTimesheetSection(userId: widget.store.userId,
                            refreshVersion: 0, showUploadWhenEmpty: true),
                        ]),
                      ),
                    ));
                    if (mounted) _select(_period);
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _payslips,
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Payslips'),
                ),
                OutlinedButton.icon(
                  onPressed: _settings,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Pay settings'),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _hpaLine(PayEstimate estimate) {
    final hpa = estimate.hpa!;
    final amount = hpa.input.actual ?? hpa.forecast;
    if (amount == null) {
      return ListTile(
        title: const Text('EU holiday pay (HPA)'),
        subtitle: Text('Not included · ${hpa.periods}/13 periods available'),
        trailing: const Icon(Icons.info_outline),
        onTap: () => _editHpa(estimate),
      );
    }
    return _amount('EU holiday pay (HPA)', amount,
      subtitle: hpa.input.actual != null ? 'Confirmed' : 'Estimate',
      onTap: () => _editHpa(estimate),
    );
  }

  Future<void> _editHpa(PayEstimate estimate) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _HpaDialog(estimate: estimate, store: widget.store),
    );
  }

  Future<void> _editOvertime(PayEstimate estimate) async {
    final form = GlobalKey<FormState>();
    final minutes = estimate.overtimeMinutes;
    var value = '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
    final result = await showDialog<({int? minutes})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit overtime worked'),
        scrollable: true,
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: value,
            keyboardType: TextInputType.datetime,
            decoration: const InputDecoration(
              labelText: 'Hours and minutes',
              helperText: 'Enter hours:minutes, for example 1:14.',
            ),
            onChanged: (text) => value = text,
            validator: (text) => RegExp(r'^\d{1,3}:[0-5]\d$').hasMatch(text?.trim() ?? '')
                ? null
                : 'Enter hours and minutes as H:MM.',
          ),
        ),
        actions: [
          if (estimate.manualOvertimeMinutes != null)
            TextButton(
              onPressed: () => Navigator.pop<({int? minutes})>(context, (minutes: null)),
              child: const Text('Use roster hours'),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              final parts = value.trim().split(':');
              Navigator.pop<({int? minutes})>(
                context, (minutes: int.parse(parts.first) * 60 + int.parse(parts.last)),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    try {
      await widget.store.saveOvertimeMinutes(estimate.period, result.minutes);
      if (mounted) _select(_period);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save your overtime adjustment.')),
      );
    }
  }

  Future<void> _editRestDays(PayEstimate estimate) async {
    final excluded = {...estimate.excludedRestDays};
    final recorded = estimate.recordedRestDays.toList();
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Edit rest days worked'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Tick the dates you actually worked. This changes this pay estimate only.',
              ),
              if (recorded.isEmpty)
                const ListTile(
                  title: Text('No completed rest-day shifts found'),
                ),
              for (final turn in recorded)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(displayDate(turn.duty.date)),
                  subtitle: Text(payMoney(turn.flatPay)),
                  value: !excluded.contains(payDateKey(turn.duty.date)),
                  onChanged: (checked) => update(() {
                    final date = payDateKey(turn.duty.date);
                    if (checked == true) {
                      excluded.remove(date);
                    } else {
                      excluded.add(date);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: recorded.isEmpty
                  ? null
                  : () => Navigator.pop(context, excluded),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    try {
      await widget.store.saveExcludedRestDays(estimate.period, selected);
      if (mounted) _select(_period);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save your rest-day adjustment.'),
        ),
      );
    }
  }

  static String _worked(int days) =>
      '$days ${days == 1 ? 'day' : 'days'} worked';

  static String _minutes(int minutes) => '${minutes ~/ 60}h ${minutes % 60}m';

  Widget _amount(
    String label,
    double amount, {
    String? subtitle,
    VoidCallback? onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(label),
      onTap: onTap,
      subtitle: subtitle == null
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    subtitle,
                    style: TextStyle(color: colors.onSecondaryContainer),
                  ),
                ),
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            payMoney(amount),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 8),
            const Icon(Icons.edit_outlined, size: 18),
          ],
        ],
      ),
    );
  }

  void _showShifts(PayEstimate estimate) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Shift breakdown')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (estimate.manualOvertimeMinutes != null)
              ListTile(
                title: Text('Edited overtime · ${_minutes(estimate.overtimeMinutes)}'),
                subtitle: const Text('Individual duties below show the roster figures.'),
                trailing: Text(payMoney(estimate.overtimePay)),
              ),
            if (estimate.breakdownTurns.isEmpty)
              const ListTile(title: Text('No working duties found')),
            for (final turn in estimate.breakdownTurns)
              PayAccentCard(
                child: ExpansionTile(
                  title: Text(displayDate(turn.duty.date)),
                  subtitle: Text(
                    turn.sunday
                        ? 'Sunday working'
                        : turn.restDay
                        ? '${estimate.plannedRestDays.contains(turn) ? 'Scheduled rest-day working' : 'Rest-day working'}${turn.overtimeMinutes > 0
                            ? ' · ${_minutes(turn.overtimeMinutes)} overtime' : ''}'
                        : '${_minutes(turn.overtimeMinutes)} overtime',
                  ),
                  trailing: Text('${estimate.plannedRestDays.contains(turn) ? '~' : ''}${payMoney(turn.amount)}'),
                  children: [
                    if (turn.restDay) ...[
                      ListTile(
                        title: const Text('Rest-day flat rate'),
                        trailing: Text(payMoney(turn.flatPay)),
                      ),
                      if (turn.overtimeMinutes > 0)
                        ListTile(
                          title: const Text('Overtime pay'),
                          trailing: Text(payMoney(turn.overtimePay)),
                        ),
                    ],
                    if (turn.baselineMinutes case final baseline?)
                      ListTile(
                        title: const Text('Overtime threshold'),
                        trailing: Text(_minutes(baseline)),
                      ),
                    if (turn.allocatedMinutes case final allocated?)
                      ListTile(
                        title: const Text('Allocated duty'),
                        trailing: Text(_minutes(allocated)),
                      ),
                    if (turn.finalMinutes case final actual?)
                      ListTile(
                        title: const Text('Latest recorded duration'),
                        trailing: Text(_minutes(actual)),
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

class _PaySettingsPage extends StatefulWidget {
  const _PaySettingsPage({required this.store, required this.period});
  final PayStore store;
  final PayPeriod period;

  @override
  State<_PaySettingsPage> createState() => _PaySettingsPageState();
}

class _PaySettingsPageState extends State<_PaySettingsPage> {
  late Future<List<PayRates>> _history = widget.store.rates();

  @override
  void initState() {
    super.initState();
    widget.store.sync.changes.addListener(_reload);
  }

  void _reload() {
    if (mounted) setState(() => _history = widget.store.rates());
  }

  @override
  void dispose() {
    widget.store.sync.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _edit(PayRates? rate, {PayRates? startingValues}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _EditPayRatesPage(
          store: widget.store,
          existing: rate,
          startingValues: startingValues,
          date: rate?.effective ?? widget.period.start,
        ),
      ),
    );
    if (mounted && saved == true)
      setState(() => _history = widget.store.rates());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pay settings')),
    body: FutureBuilder<List<PayRates>>(
      future: _history,
      builder: (context, snapshot) {
        final entries = snapshot.data;
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _history = widget.store.rates()),
              child: const Text('Could not load settings. Retry'),
            ),
          );
        }
        if (entries == null)
          return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _PaySyncLine(widget.store.sync),
            const SizedBox(height: 12),
            for (final rate in entries.reversed)
              Card(
                child: ListTile(
                  title: Text('Effective from ${displayDate(rate.effective)}'),
                  subtitle: Text(
                    '${payMoney(rate.salary)} a year · ${rate.taxCode}',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _edit(rate),
                ),
              ),
            FilledButton.icon(
              onPressed: () => _edit(null, startingValues: entries.lastOrNull),
              icon: const Icon(Icons.add),
              label: Text(entries.isEmpty ? 'Set up pay' : 'Add a rate change'),
            ),
          ],
        );
      },
    ),
  );
}

double? _readAmount(String value) {
  final input = value.trim().replaceAll(',', '');
  if (!RegExp(r'^\d+(?:\.\d{1,4})?$').hasMatch(input)) return null;
  final number = double.tryParse(input);
  return number != null && number.isFinite ? number : null;
}

class _EditPayRatesPage extends StatefulWidget {
  const _EditPayRatesPage({
    required this.store,
    required this.existing,
    required this.startingValues,
    required this.date,
  });

  final PayStore store;
  final PayRates? existing;
  final PayRates? startingValues;
  final DateTime date;

  @override
  State<_EditPayRatesPage> createState() => _EditPayRatesPageState();
}

class _EditPayRatesPageState extends State<_EditPayRatesPage> {
  final _form = GlobalKey<FormState>();
  PayRates? get _initial => widget.existing ?? widget.startingValues;
  late DateTime _effective = widget.date;
  late final _tax = TextEditingController(text: _initial?.taxCode ?? '');
  late final _amounts = List.generate(
    PayRates.labels.length,
    (index) => TextEditingController(
      text: _initial?.amounts[index].toString() ?? (index < 4 ? '' : '0'),
    ),
  );
  bool _saving = false;

  @override
  void dispose() {
    _tax.dispose();
    for (final input in _amounts) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _effective,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (mounted && date != null) {
      setState(
        () => _effective = DateTime.utc(date.year, date.month, date.day),
      );
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.store.saveRates(
        PayRates(
          _effective,
          _tax.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' '),
          _amounts.map((input) => _readAmount(input.text)!).toList(),
        ),
        replaces: widget.existing?.effective,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save pay settings.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit pay settings')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('Effective from'),
            subtitle: Text(displayDate(_effective)),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: _saving ? null : _pickDate,
          ),
          for (var index = 0; index < PayRates.labels.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                enabled: !_saving,
                controller: _amounts[index],
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: PayRates.labels[index],
                  prefixText: '£',
                ),
                validator: (text) => _readAmount(text ?? '') == null
                    ? 'Enter an amount of £0 or more'
                    : null,
              ),
            ),
          TextFormField(
            enabled: !_saving,
            controller: _tax,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'PAYE tax code'),
            validator: (text) => (text ?? '').trim().isEmpty
                ? 'Enter the code shown on your payslip'
                : null,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save changes'),
          ),
        ],
      ),
    ),
  );
}

class _PayslipsPage extends StatefulWidget {
  const _PayslipsPage({required this.store, required this.period});
  final PayStore store;
  final PayPeriod period;

  @override
  State<_PayslipsPage> createState() => _PayslipsPageState();
}

class _PayslipsPageState extends State<_PayslipsPage> {
  late Future<List<SavedPayslip>> _slips = widget.store.payslips();

  @override
  void initState() {
    super.initState();
    widget.store.sync.changes.addListener(_reload);
  }

  void _reload() {
    if (mounted) setState(() => _slips = widget.store.payslips());
  }

  @override
  void dispose() {
    widget.store.sync.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _add() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            _AddPayslipPage(store: widget.store, defaultPeriod: widget.period),
      ),
    );
    if (mounted && saved == true)
      setState(() => _slips = widget.store.payslips());
  }

  String? _opening;

  void _open(SavedPayslip slip) async {
    if (_opening != null) return;
    setState(() => _opening = slip.revision);
    try {
      slip = await widget.store.withAttachment(slip);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Could not load the original. Reconnect and refresh payslips.'),
      ));
      return;
    } finally {
      if (mounted) setState(() => _opening = null);
    }
    if (!mounted) return;
    final viewEstimate = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => _PayslipDetail(slip: slip)),
    );
    if (mounted && viewEstimate == true) Navigator.pop(context, slip.period);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Payslips')),
    body: FutureBuilder<List<SavedPayslip>>(
      future: _slips,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _slips = widget.store.payslips()),
              child: const Text('Could not load payslips. Retry'),
            ),
          );
        }
        final items = snapshot.data;
        if (items == null)
          return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _PaySyncLine(widget.store.sync),
            if (items.isEmpty)
              const ListTile(title: Text('No payslips saved yet')),
            for (final slip in items)
              Card(
                child: ListTile(
                  title: Text('Period ending ${displayDate(slip.period.end)}'),
                  subtitle: Text('Actual take-home ${payMoney(slip.net)}'),
                  trailing: _opening == slip.revision
                      ? const SizedBox.square(dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.chevron_right),
                  onTap: () => _open(slip),
                ),
              ),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add payslip'),
            ),
          ],
        );
      },
    ),
  );
}

class _AddPayslipPage extends StatefulWidget {
  const _AddPayslipPage({required this.store, required this.defaultPeriod});
  final PayStore store;
  final PayPeriod defaultPeriod;

  @override
  State<_AddPayslipPage> createState() => _AddPayslipPageState();
}

class _AddPayslipPageState extends State<_AddPayslipPage> {
  late PayPeriod _period = widget.defaultPeriod;
  final _form = GlobalKey<FormState>();
  final _net = TextEditingController();
  PlatformFile? _file;
  bool _saving = false;

  @override
  void dispose() {
    _net.dispose();
    super.dispose();
  }

  void _notice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _pick() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true,
      );
      if (!mounted || result == null) return;
      final file = result.files.single;
      if (file.bytes == null || file.size > 2 * 1024 * 1024) {
        _notice('Choose a PDF or image up to 2 MB.');
        return;
      }
      setState(() => _file = file);
    } catch (_) {
      if (mounted) _notice('Could not open the file picker.');
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final existing = await widget.store.payslips();
      if (!mounted) return;
      if (existing.any((slip) => slip.period.start == _period.start)) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Replace saved payslip?'),
            content: const Text('This pay period already has a payslip.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (replace != true) {
          setState(() => _saving = false);
          return;
        }
      }
      await widget.store.savePayslip(
        SavedPayslip(
          _period,
          _readAmount(_net.text)!,
          _file?.name ?? '',
          _file?.bytes == null ? '' : base64Encode(_file!.bytes!),
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _notice('Could not save this payslip. Check available device storage.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Add payslip')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('Period ending'),
            subtitle: Text(displayDate(_period.end)),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: _saving
                ? null
                : () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _period.end,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (mounted && date != null)
                      setState(() => _period = PayPeriod.containing(date));
                  },
          ),
          TextFormField(
            controller: _net,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Net pay shown on payslip',
              prefixText: '£',
            ),
            validator: (text) => _readAmount(text ?? '') == null
                ? 'Enter the payslip net pay'
                : null,
          ),
          ListTile(
            onTap: _saving ? null : _pick,
            leading: const Icon(Icons.attach_file),
            title: Text(
              _file?.name ?? 'Attach original PDF or image (optional)',
            ),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save payslip'),
          ),
        ],
      ),
    ),
  );
}

class _PayslipDetail extends StatefulWidget {
  const _PayslipDetail({required this.slip});
  final SavedPayslip slip;

  @override
  State<_PayslipDetail> createState() => _PayslipDetailState();
}

class _PayslipDetailState extends State<_PayslipDetail> {
  Uint8List? _file;
  PdfControllerPinch? _pdf;

  @override
  void initState() {
    super.initState();
    final slip = widget.slip;
    if (slip.encodedFile.isNotEmpty) {
      _file = base64Decode(slip.encodedFile);
      if (!kIsWeb && slip.name.toLowerCase().endsWith('.pdf')) {
        _pdf = PdfControllerPinch(document: PdfDocument.openData(_file!));
      }
    }
  }

  @override
  void dispose() {
    _pdf?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slip = widget.slip;
    final file = _file;
    final pdf = _pdf;
    return Scaffold(
      appBar: AppBar(title: Text('Payslip · ${displayDate(slip.period.end)}')),
      body: Column(
        children: [
          PayAccentCard(
            child: ListTile(
              title: const Text('Actual take-home'),
              subtitle: Text(
                payMoney(slip.net),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('View estimate for this period'),
          ),
          if (pdf != null)
            Expanded(child: PdfViewPinch(controller: pdf))
          else if (file != null && slip.name.toLowerCase().endsWith('.pdf'))
            OutlinedButton(
              onPressed: () {
                try {
                  openPayslipPdf(file);
                } catch (_) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not open the original PDF.'),
                    ),
                  );
                }
              },
              child: const Text('Open original PDF'),
            )
          else if (file != null)
            Expanded(
              child: InteractiveViewer(
                child: Center(
                  child: Image.memory(
                    file,
                    errorBuilder: (_, _, _) =>
                        const Text('Could not display this image'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PaySyncLine extends StatelessWidget {
  const _PaySyncLine(this.sync);
  final PaySync sync;

  String _describe(String key, PayRow row) {
    final value = row.payload;
    if (value == null) return key.startsWith('rate.') ? 'Removed' : 'Use roster hours';
    if (key.startsWith('rate.')) {
      final rate = PayRates.fromJson(value);
      return [
        'Tax code ${rate.taxCode}',
        for (var i = 0; i < PayRates.labels.length; i++)
          '${PayRates.labels[i]}  ${payMoney(rate.amounts[i])}',
      ].join('\n');
    }
    if (key.startsWith('hpa.')) {
      final input = HpaInput.fromJson(value);
      return [
        if (input.actual != null) 'Confirmed ${payMoney(input.actual!)}'
        else 'Estimate',
        input.includeBriefings ? 'With briefings' : 'Without briefings',
        'Arrears ${payMoney(input.arrears)}',
      ].join('\n');
    }
    if (key.startsWith('slip.')) {
      return '${payMoney(value['net'])}  ${value['name']}';
    }
    if (value is List) return value.isEmpty ? 'None excluded' : value.join(', ');
    return '$value minutes';
  }

  Future<void> _review(BuildContext context) async {
    if (sync.conflicts.isEmpty) return;
    final key = sync.conflicts.keys.first;
    final server = sync.conflicts[key]!;
    try {
      final local = (await sync.rows())[key]!;
      if (!context.mounted) return;
      final label = switch (key.split('.').first) {
        'rate' => 'Pay settings',
        'slip' => 'Payslip',
        'hpa' => 'EU holiday pay (HPA)',
        'excluded-rest-days' => 'Excluded rest days',
        _ => 'Overtime',
      };
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$label · ${key.split('.').last}'),
          content: SingleChildScrollView(child: Text(
            'These versions differ. The one you keep will replace the other.\n\n'
            'This device\n${_describe(key, local)}\n\n'
            'Your account\n${_describe(key, server)}',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context),
                child: const Text('Decide later')),
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep account version')),
            TextButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Keep this device’s version')),
          ],
        ),
      );
      if (choice != null) {
        await sync.resolve(key, local, server, keepLocal: choice);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not apply the choice. Please review again.'),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<PayStatus>(
    valueListenable: sync.status,
    builder: (context, status, _) {
      final review = status == PayStatus.conflict;
      final busy = status == PayStatus.checking;
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(switch (status) {
          PayStatus.synced => Icons.cloud_done_outlined,
          PayStatus.checking => Icons.sync,
          PayStatus.pending => Icons.cloud_off_outlined,
          PayStatus.conflict => Icons.warning_amber_rounded,
        }, color: status == PayStatus.synced ? _green : null),
        title: Text(switch (status) {
          PayStatus.synced => 'Pay synced to your account',
          PayStatus.checking => 'Syncing pay…',
          PayStatus.pending => 'Pay sync pending · showing local data',
          PayStatus.conflict => 'Different pay details on another device',
        }),
        trailing: busy ? null : TextButton(
          onPressed: () => review ? _review(context) : sync.refresh(),
          child: Text(review ? 'Review' : 'Sync now'),
        ),
      );
    },
  );
}

class _HpaDialog extends StatefulWidget {
  const _HpaDialog({required this.estimate, required this.store});
  final PayEstimate estimate;
  final PayStore store;

  @override
  State<_HpaDialog> createState() => _HpaDialogState();
}

class _HpaDialogState extends State<_HpaDialog> {
  HpaEstimate get _hpa => widget.estimate.hpa!;
  HpaInput get _input => _hpa.input;
  late bool _briefings = _input.includeBriefings;
  late String _arrears = _input.arrears.toStringAsFixed(2);
  late String _actual = _input.actual?.toStringAsFixed(2) ?? '';
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  HpaInput get _edited => HpaInput(
    priorEstimate: _input.priorEstimate,
    withBriefings: _input.withBriefings,
    includeBriefings: _briefings,
    arrears: _readAmount(_arrears) ?? 0,
    actual: _readAmount(_actual),
  );

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.store.saveHpa(widget.estimate.period, _edited);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save EU holiday pay. Please try again.';
        });
      }
    }
  }

  Widget _moneyField(String label, String initial, ValueChanged<String> change) =>
      TextFormField(
        enabled: !_saving,
        initialValue: initial,
        decoration: InputDecoration(labelText: label, prefixText: '£ '),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (value) {
          final text = (value ?? '').trim();
          if (text.isEmpty) return null;
          return RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$').hasMatch(text)
              && _readAmount(text) != null ? null : 'Enter pounds and pence';
        },
        onChanged: (value) => setState(() => change(value)),
      );

  @override
  Widget build(BuildContext context) {
    final period = widget.estimate.period;
    final reference = period.hpaReference;
    final prior = _input.priorEstimate;
    final forecast = HpaEstimate(_edited, periods: _hpa.periods,
        overtime: _hpa.overtime, restDays: _hpa.restDays,
        sundays: _hpa.sundays, briefings: _hpa.briefings).forecast;
    return AlertDialog(
      title: const Text('EU holiday pay (HPA)'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Payday ${displayDate(period.payday)}',
                style: Theme.of(context).textTheme.titleMedium),
            const Text('Second scheduled payday, before bank holiday changes.'),
            const SizedBox(height: 14),
            if (prior != null) ...[
              const Text('Provisional estimate from prior payslips and timesheets.'),
              const SizedBox(height: 8),
              Text('Without briefings  ${payMoney(prior)}'),
              if (_input.withBriefings != null)
                Text('With briefings  ${payMoney(_input.withBriefings!)}'),
            ] else ...[
              const Text('Provisional method · 4/52 of eligible extra earnings'),
              Text('${displayDate(reference.first.start)} – ${displayDate(reference.last.end)}'),
              const SizedBox(height: 8),
              if (_hpa.periods < 13)
                Text('Only ${_hpa.periods}/13 periods available. Check for missing '
                    'roster dates, times or pay rates. No partial estimate is added.')
              else ...[
                Text('Overtime including RDW  ${payMoney(_hpa.overtime)}'),
                Text('Rest-day payments  ${payMoney(_hpa.restDays)}'),
                Text('Sunday payments  ${payMoney(_hpa.sundays)}'),
                Text('Briefings  ${payMoney(_hpa.briefings)}'),
              ],
              _moneyField('Extra eligible arrears', _arrears, (v) => _arrears = v),
              const Text('Only add arrears missing from the recorded earnings.'),
            ],
            if (prior == null || _input.withBriefings != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include briefings'),
                value: _briefings,
                onChanged: _saving ? null : (v) => setState(() => _briefings = v),
              ),
            if (forecast != null)
              Text('Estimated gross  ${payMoney(forecast)}',
                  style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            _moneyField('Confirmed HPA gross', _actual, (v) => _actual = v),
            const Text('Leave blank until the payslip arrives. A confirmed figure '
                'replaces the estimate. Enter 0 if no HPA was paid.'),
            if (forecast != null && _edited.actual != null)
              Text('Difference  ${payMoney(_edited.actual! - forecast)}'),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}
