import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef PayRows = Map<String, PayRow>;

class PayRow {
  const PayRow(this.revision, this.payload, {this.base, this.legacy = false});

  final String revision;
  final dynamic payload;

  // null = acknowledged, empty = insert only, otherwise the server revision
  // observed before the first offline edit.
  final String? base;
  final bool legacy;

  static final _random = Random.secure();

  factory PayRow.edit(dynamic value, PayRow? previous, {bool legacy = false}) {
    final id = List.generate(16, (_) =>
        _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return PayRow(id, value,
        base: previous?.base ?? previous?.revision ?? '', legacy: legacy);
  }

  factory PayRow.fromJson(Map<String, dynamic> json) => PayRow(
    json['revision'] as String, json['payload'],
    base: json['base'] as String?, legacy: json['legacy'] == true,
  );

  Map<String, dynamic> toJson() => {
    'revision': revision, 'payload': payload,
    if (base != null) 'base': base,
    if (legacy) 'legacy': true,
  };

  PayRow get acknowledged => PayRow(revision, payload, legacy: legacy);
}

abstract interface class PayRemote {
  Future<PayRows> read();
  Future<void> write(String key, PayRow row, String? attachment);
  Future<String> download(String key, String revision);
}

class AccountPayRemote implements PayRemote {
  AccountPayRemote(this.uid);
  final String uid;

  SupabaseClient get _client {
    final client = Supabase.instance.client;
    if (client.auth.currentUser?.id != uid) throw StateError('Signed out');
    return client;
  }

  @override
  Future<PayRows> read() async {
    final result = <String, PayRow>{};
    String? after;
    while (true) {
      var query = _client.from('pay_records')
          .select('item,revision,payload').eq('user_id', uid);
      if (after != null) query = query.gt('item', after);
      final batch = await query.order('item').limit(250)
          .timeout(const Duration(seconds: 12));
      for (final row in batch) {
        result[row['item'] as String] = PayRow.fromJson(row);
      }
      if (batch.length < 250) return result;
      after = batch.last['item'] as String;
    }
  }

  @override
  Future<void> write(String key, PayRow row, String? attachment) async {
    final fields = {
      'revision': row.revision, 'payload': row.payload, 'attachment': attachment,
    };
    final table = _client.from('pay_records');
    if (row.base == '') {
      await table.insert({'user_id': uid, 'item': key, ...fields})
          .select('revision').single().timeout(const Duration(seconds: 30));
    } else {
      // Compare-and-set. Zero changed rows or a concurrent insert forces a
      // fresh read. Never retry a stale write with an unconditional upsert.
      await table.update(fields).eq('user_id', uid).eq('item', key)
          .eq('revision', row.base!).select('revision').single()
          .timeout(const Duration(seconds: 30));
    }
  }

  @override
  Future<String> download(String key, String revision) async {
    final result = await _client.from('pay_records').select('attachment')
        .eq('user_id', uid).eq('item', key).eq('revision', revision)
        .single().timeout(const Duration(seconds: 30));
    return result['attachment'] as String;
  }
}

enum PayStatus { checking, synced, pending, conflict }

class PaySync {
  PaySync(this.uid, this.remote, this.prefs);
  final String uid;
  final PayRemote remote;
  final SharedPreferencesAsync prefs;
  final status = ValueNotifier(PayStatus.checking);
  final changes = ValueNotifier(0);
  final conflicts = <String, PayRow>{};

  String get _prefix => 'pay.$uid.';
  String get _index => '${_prefix}index.v1';
  String _file(String revision) => '${_prefix}file.$revision';

  // Serialize local read/modify/write only. Network requests never hold
  // this queue, so edits can still be saved during a slow connection.
  Future<void> _tail = Future.value();
  Future<T> _local<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<PayRows> rows() => _local(_read);

  Future<PayRows> _read() async {
    final saved = await prefs.getString(_index);
    if (saved != null) {
      return (jsonDecode(saved) as Map<String, dynamic>)
          .map((key, value) => MapEntry(key, PayRow.fromJson(value)));
    }
    // Import only existing values. Preserve original preferences and point
    // at original attachments so migration needs no second copy of a PDF.
    final rows = <String, PayRow>{};
    for (final kind in ['rate', 'slip']) {
      final list = await prefs.getStringList('$_prefix${kind}s') ?? [];
      for (final entry in list) {
        final map = jsonDecode(entry) as Map<String, dynamic>;
        final date = map[kind == 'rate' ? 'effective' : 'start'] as String;
        map.remove('file');
        rows['$kind.${date.substring(0, 10)}'] =
            PayRow.edit(map, null, legacy: true);
      }
    }
    for (final key in await prefs.getKeys()) {
      if (!key.startsWith(_prefix)) continue;
      final name = key.substring(_prefix.length);
      if (name.startsWith('excluded-rest-days.')) {
        final days = await prefs.getStringList(key);
        if (days != null) rows[name] = PayRow.edit(days, null);
      } else if (name.startsWith('overtime-minutes.')) {
        final minutes = await prefs.getInt(key);
        if (minutes != null) rows[name] = PayRow.edit(minutes, null);
      }
    }
    await _save(rows);
    return rows;
  }

  Future<void> _save(PayRows rows) => prefs.setString(_index, jsonEncode(rows));

  Future<void> edit(Map<String, dynamic> updates, {String? file}) async {
    await _local(() async {
      final rows = await _read();
      final oldFiles = <String>[];
      for (final entry in updates.entries) {
        final old = rows[entry.key];
        final next = PayRow.edit(entry.value, old);
        if (entry.key.startsWith('slip.')) {
          if (old != null) oldFiles.add(old.revision);
          if (file != null && file.isNotEmpty) {
            await prefs.setString(_file(next.revision), file);
          }
        }
        rows[entry.key] = next;
      }
      await _save(rows);
      for (final id in oldFiles) {
        await _discard(id);
      }
    });
    changes.value++;
    unawaited(refresh(again: true));
  }

  Future<void> _discard(String id) async {
    try {
      await prefs.remove(_file(id));
    } catch (_) { /* Unused cache entry. */ }
  }

  Future<String?> _attachment(String key, PayRow row) async {
    if (!key.startsWith('slip.') || row.payload == null ||
        row.payload['name'] == '') return null;
    if (row.legacy) {
      for (final raw in await prefs.getStringList('${_prefix}slips') ?? <String>[]) {
        final slip = jsonDecode(raw);
        if (slip['start'] == row.payload['start']) return slip['file'] as String;
      }
    }
    final cached = await prefs.getString(_file(row.revision));
    if (cached != null) return cached;
    if (row.base != null) throw StateError('Original attachment unavailable');
    final data = await remote.download(key, row.revision);
    try {
      await prefs.setString(_file(row.revision), data);
    } catch (_) { /* Still allow viewing if the device cache is full. */ }
    return data;
  }

  Future<String> attachment(String key, String revision) async {
    final row = (await rows())[key];
    if (row == null || row.revision != revision) {
      throw StateError('Payslip changed');
    }
    return await _attachment(key, row) ?? '';
  }

  Future<void>? _running;
  bool _repeat = false;

  Future<void> refresh({bool again = false}) {
    if (_running != null) {
      if (again) _repeat = true;
      return _running!;
    }
    return _running = _run().whenComplete(() {
      _running = null;
    });
  }

  Future<void> _run() async {
    do {
      _repeat = false;
      status.value = PayStatus.checking;
      try {
        await _sync();
      } catch (_) {
        status.value = PayStatus.pending;
      }
    } while (_repeat);
  }

  Future<void> _sync() async {
    final local = await rows();
    final account = await remote.read();
    final accepted = <String, PayRow>{};
    final different = <String, PayRow>{};
    var failed = false;
    for (final entry in local.entries) {
      final key = entry.key;
      final row = entry.value;
      final server = account[key];
      if (row.base == null) {
        if (server == null) failed = true;
        continue;
      }
      if (server?.revision == row.revision) {
        // A previous upload succeeded but its response was lost.
        accepted[key] = row.acknowledged;
      } else if ((server?.revision ?? '') != row.base) {
        if (server != null) {
          different[key] = server;
        } else {
          failed = true;
        }
      } else {
        try {
          await remote.write(key, row, await _attachment(key, row));
          accepted[key] = row.acknowledged;
        } catch (_) {
          failed = true;
        }
      }
    }
    var changed = false;
    await _local(() async {
      final current = await _read();
      final discard = <String>[];
      for (final entry in account.entries) {
        final key = entry.key;
        final old = current[key];
        if (old?.revision != local[key]?.revision ||
            old?.base != null || old?.revision == entry.value.revision) continue;
        if (old != null && key.startsWith('slip.')) discard.add(old.revision);
        current[key] = entry.value;
        changed = true;
      }
      for (final entry in accepted.entries) {
        final now = current[entry.key];
        if (now == null) continue;
        // A local save made during upload is still pending on top of the
        // revision we just wrote.
        current[entry.key] = now.revision == entry.value.revision
            ? entry.value
            : PayRow(now.revision, now.payload, base: entry.value.revision);
      }
      if (changed || accepted.isNotEmpty) await _save(current);
      for (final id in discard) {
        await _discard(id);
      }
      conflicts..clear()..addAll(different);
    });
    if (changed) changes.value++;
    status.value = conflicts.isNotEmpty ? PayStatus.conflict
        : failed ? PayStatus.pending : PayStatus.synced;
  }

  Future<void> resolve(String key, PayRow local, PayRow server,
      {required bool keepLocal}) async {
    await _local(() async {
      final current = await _read();
      if (current[key]?.revision != local.revision ||
          conflicts[key]?.revision != server.revision) {
        throw StateError('Changed during review');
      }
      current[key] = keepLocal
          ? PayRow(local.revision, local.payload,
              base: server.revision, legacy: local.legacy)
          : server;
      await _save(current);
      conflicts.remove(key);
      if (!keepLocal && key.startsWith('slip.')) await _discard(local.revision);
    });
    changes.value++;
    await refresh(again: true);
  }
}
