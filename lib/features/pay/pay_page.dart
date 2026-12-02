import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/formatters/roster_date_format.dart';
import 'pay_store.dart';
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

class _HomePayCardState extends State<HomePayCard> {
  late Future<PayEstimate?> _estimate;

  @override
  void initState() {
    super.initState();
    PayStore.changes.addListener(_refresh);
    _estimate = _load();
  }

  Future<PayEstimate?> _load() =>
      PayStore(widget.userId).estimate(PayPeriod.containing(DateTime.now()));

  void _refresh() => setState(() => _estimate = _load());

  @override
  void didUpdateWidget(covariant HomePayCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.refreshVersion != widget.refreshVersion) {
      _estimate = _load();
    }
  }

  @override
  void dispose() {
    PayStore.changes.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PayEstimate?>(
    future: _estimate,
    builder: (context, snapshot) {
      final estimate = snapshot.data;
      final net = estimate?.net;
      return PayAccentCard(
        onTap: () => openPayCalculator(context),
        child: ListTile(
          leading: const Icon(Icons.payments_outlined, color: _green),
          title: const Text('Estimated take-home'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                net == null
                    ? (snapshot.connectionState == ConnectionState.waiting
                          ? 'Calculating…'
                          : snapshot.hasError || estimate != null
                          ? 'Estimate unavailable'
                          : 'Set up Pay Calculator')
                    : payMoney(net),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Text('Current 4-week pay period'),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
        ),
      );
    },
  );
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
                  PayAccentCard(
                    child: ListTile(
                      title: const Text('Estimated take-home'),
                      subtitle: Text(
                        estimate.net == null
                            ? 'Unavailable for this tax code or year'
                            : payMoney(estimate.net!),
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                    ),
                  ),
                  Card(
                    child: Column(
                      children: [
                        _amount('Basic pay', estimate.basic),
                        if (estimate.safetyBrief != 0)
                          _amount('Driver safety brief', estimate.safetyBrief),
                        _amount(
                          'Overtime',
                          estimate.total(estimate.overtime),
                          subtitle: _minutes(
                            estimate.overtime.fold(
                              0,
                              (sum, turn) => sum + turn.overtimeMinutes,
                            ),
                          ),
                        ),
                        _amount(
                          'Rest-day working',
                          estimate.total(estimate.restDays),
                          subtitle: _restDayCount(estimate),
                        ),
                        if (estimate.sundays.isNotEmpty)
                          _amount(
                            'Sunday working',
                            estimate.total(estimate.sundays),
                            subtitle: _worked(estimate.sundays.length),
                          ),
                        _amount('Gross pay', estimate.gross),
                      ],
                    ),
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

  String _restDayCount(PayEstimate estimate) {
    final now = DateTime.now();
    final worked = estimate.restDays
        .where((turn) => PayStore.hasFinished(turn.duty, now))
        .length;
    final scheduled = estimate.restDays.length - worked;
    return scheduled == 0
        ? _worked(worked)
        : '${_worked(worked)} · $scheduled scheduled';
  }

  static String _worked(int days) =>
      '$days ${days == 1 ? 'day' : 'days'} worked';

  static String _minutes(int minutes) => '${minutes ~/ 60}h ${minutes % 60}m';

  Widget _amount(String label, double amount, {String? subtitle}) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(label),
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
      trailing: Text(
        payMoney(amount),
        style: const TextStyle(fontWeight: FontWeight.bold),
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
            if (estimate.turns.isEmpty)
              const ListTile(title: Text('No working duties found')),
            for (final turn in estimate.turns)
              PayAccentCard(
                child: ExpansionTile(
                  title: Text(displayDate(turn.duty.date)),
                  subtitle: Text(
                    turn.sunday
                        ? 'Sunday working'
                        : turn.restDay
                        ? 'Rest-day working'
                        : '${_minutes(turn.overtimeMinutes)} overtime',
                  ),
                  trailing: Text(payMoney(turn.amount)),
                  children: [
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
      builder