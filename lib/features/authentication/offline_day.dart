import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import 'offline_cards.dart';
import 'offline_edits.dart';
import 'saved_roster.dart';

Future<void> savedDay(BuildContext context, DateTime date, Duty? duty) async {
  final uid = Supabase.instance.client.auth.currentUser?.id;
  if (uid == null) return;
  final day = localDay(date);
  final prefs = await SharedPreferences.getInstance();
  final snapshot = await readOfflineRoster(uid);
  if (snapshot == null || !context.mounted) return;
  final base = snapshot['baseline'];
  String key(String kind) => queueKey(uid, day, kind);
  final times = jsonDecode(prefs.getString(key('time')) ?? '{}');
  final notes = jsonDecode(prefs.getString(key('note')) ?? '{}');
  final noteRow = base?['note_$day'];
  final timeRow = base?['time_$day'];
  String note = notes['note'] ?? noteRow?['note'] ?? '';
  String start = times['on'] ?? duty?.bookOn ?? '';
  String finish = times['off'] ?? duty?.bookOff ?? '';
  final form = GlobalKey<FormState>();
  final canEdit = base != null && duty != null && duty.dutyType.countsAsWorking &&
      duty.hasTimes && times.isEmpty;
  final image = duty == null || times.isNotEmpty ? null : savedImage(uid, duty);
  var busy = false;
  String? error;
  await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, update) {
      Widget time(String label, String value, ValueChanged<String> change) => TextFormField(
        initialValue: value, decoration: InputDecoration(labelText: label),
        keyboardType: TextInputType.datetime,
        validator: (s) => validTime(s ?? '') ? null : 'Use HH:mm',
        onChanged: change,
      );
      Future<void> save() async {
        if (busy || !form.currentState!.validate()) return;
        update(() => busy = true);
        try {
          Future<void> queue(String kind, dynamic row, Map<String,dynamic> values) async {
            if (Supabase.instance.client.auth.currentUser?.id != uid ||
                prefs.containsKey(key(kind)) ||
                !await prefs.setString(key(kind), jsonEncode({
                  'kind': kind, 'day': day, 'version': row?['updated_at'] ?? '', ...values,
                }))) throw StateError('Unable to queue edit');
          }
          if (canEdit && (start != duty.bookOn || finish != duty.bookOff)) {
            await queue('time', timeRow, {'signature': dutySignature(duty),
              'on': start, 'off': finish, 'turn': duty.turnNumber});
          }
          if (notes.isEmpty && note.trim() != (noteRow?['note'] ?? '')) {
            await queue('note', noteRow, {'note': note.trim()});
          }
          if (ctx.mounted) Navigator.pop(ctx);
        } catch (_) {
          if (ctx.mounted) update(() {
            busy = false;
            error = 'Could not save all changes. Reopen this date to check pending edits.';
          });
        }
      }
      return AlertDialog(
        title: Text(MaterialLocalizations.of(ctx).formatFullDate(date)),
        content: SingleChildScrollView(child: Form(key: form, child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            Text(duty?.baseHolidayName ?? duty?.displayTurnLabel ?? duty?.dutyType.name ?? 'No saved duty'),
            if (times.isNotEmpty || notes.isNotEmpty) const Text('Pending sync'),
            if (canEdit) ...[
              time('Book on', start, (v) => start = v),
              time('Book off', finish, (v) => finish = v),
            ] else if (start.isNotEmpty) Text('$start – $finish'),
            if (base != null) TextFormField(initialValue: note, maxLines: 3,
              readOnly: notes.isNotEmpty, onChanged: (v) => note = v,
              decoration: const InputDecoration(labelText: 'Personal note')),
            if (image != null) FutureBuilder(future: image, builder: (ctx, result) {
              final bytes = result.data;
              if (bytes == null) return const SizedBox.shrink();
              return FilledButton(onPressed: () => Navigator.push<void>(ctx,
                MaterialPageRoute(builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Saved job card')),
                  body: Center(child: InteractiveViewer(maxScale: 8, child: Image.memory(bytes))),
                ))), child: Text('Open Job Card (${duty?.isAmendedTurn == true ? "STP" : "LTP"})'));
            }),
            if (error != null) Text(error!),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (base != null && (canEdit || notes.isEmpty))
            FilledButton(onPressed: busy ? null : save, child: const Text('Save offline')),
        ],
      );
    },
  ));
}

Future<void> reviewPending(BuildContext context, RosterConnection connection) async {
  final prefs = await SharedPreferences.getInstance();
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (ctx) => SimpleDialog(
    title: const Text('Unsynced edits'),
    children: [
      const Padding(padding: EdgeInsets.all(16), child: Text(
        'A newer change or failed upload may be blocking these edits. Check the live entry before discarding your local copy.')),
      for (final key in connection.pending)
        if (prefs.containsKey(key)) Builder(builder: (ctx) {
          final raw = prefs.getString(key)!;
          final item = jsonDecode(raw);
          return ListTile(title: Text(item['day']),
            subtitle: Text(item['note'] ?? "${item['on']} – ${item['off']}"),
            trailing: TextButton(child: const Text('Discard'), onPressed: () async {
              final yes = await showDialog<bool>(context: ctx, builder: (d) => AlertDialog(
                title: const Text('Discard this offline change?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard')),
                ],
              ));
              if (yes != true) return;
              if (prefs.getString(key) == raw) await prefs.remove(key);
              if (ctx.mounted) Navigator.pop(ctx);
              await connection.check();
            }));
        }),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
    ],
  ));
}
