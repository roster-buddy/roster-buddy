import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/pay_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryPrefs extends Fake implements SharedPreferencesAsync {
  final values = <String, Object>{};

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async =>
      values.keys.toSet();

  @override
  Future<String?> getString(String key) async => values[key] as String?;

  @override
  Future<int?> getInt(String key) async => values[key] as int?;

  @override
  Future<List<String>?> getStringList(String key) async =>
      values[key] as List<String>?;

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

class Account implements PayRemote {
  final rows = <String, PayRow>{};
  final files = <String, String>{};
  bool online = true;
  bool loseReply = false;
  int writes = 0;
  Completer<void>? delay;
  final started = Completer<void>();

  @override
  Future<PayRows> read() async {
    if (!online) throw StateError('Offline');
    return {...rows};
  }

  @override
  Future<void> write(String key, PayRow row, String? attachment) async {
    if (!started.isCompleted) started.complete();
    await delay?.future;
    if (!online || (rows[key]?.revision ?? '') != row.base) {
      throw StateError('Rejected');
    }
    writes++;
    rows[key] = PayRow(row.revision, row.payload);
    if (attachment != null) files[row.revision] = attachment;
    if (loseReply) throw StateError('No response');
  }

  @override
  Future<String> download(String key, String revision) async {
    if (!online) throw StateError('Offline');
    return files[revision]!;
  }
}

void main() {
  const overtime = 'overtime-minutes.2026-11-29';
  const excluded = 'excluded-rest-days.2026-11-29';
  const slip = 'slip.2026-11-29';
  const rate = 'rate.2026-01-01';

  test('empty iPad first, then legacy phone, then restore without blank writes', () async {
    final account = Account();
    final phonePrefs = MemoryPrefs();
    phonePrefs.values.addAll({
      'pay.a.rates': [jsonEncode({
        'effective': '2026-01-01T00:00:00.000Z', 'taxCode': 'BR',
        'amounts': [100, 10, 5, 1, 0, 1, 0, 0],
      })],
      'pay.a.slips': [jsonEncode({
        'start': '2026-11-29T00:00:00.000Z', 'net': 10,
        'name': 'pay.pdf', 'file': 'dGVzdA==',
      })],
      'pay.a.$overtime': 40,
      'pay.a.$excluded': ['2026-12-03'],
      'pay.b.overtime-minutes.2026-12-27': 111,
    });
    final phone = PaySync('a', account, phonePrefs);
    final pad = PaySync('a', account, MemoryPrefs());
    await pad.refresh();
    expect(account.writes, 0);
    await phone.refresh();
    await pad.refresh();
    final data = await pad.rows();
    expect(data.keys, unorderedEquals([overtime, excluded, slip, rate]));
    expect(data[rate]!.payload['taxCode'], 'BR');
    expect(data[excluded]!.payload, ['2026-12-03']);
    expect(data[overtime]!.payload, 40);
    expect(data[slip]!.payload.containsKey('file'), false);
    expect(await pad.attachment(slip, data[slip]!.revision), 'dGVzdA==');
    account.online = false;
    expect(await pad.attachment(slip, data[slip]!.revision), 'dGVzdA==');
    expect(account.writes, 4);
    expect(phonePrefs.values.containsKey('pay.a.slips'), isTrue);
  });

  test('offline changes survive restart and clearing overtime propagates', () async {
    final account = Account();
    final prefs = MemoryPrefs();
    final phone = PaySync('a', account, prefs);
    final pad = PaySync('a', account, MemoryPrefs());
    account.online = false;
    await phone.edit({overtime: 0, excluded: ['2026-12-03']});
    await phone.refresh();
    expect(phone.status.value, PayStatus.pending);
    account.online = true;
    final restarted = PaySync('a', account, prefs);
    await restarted.refresh();
    await pad.refresh();
    expect((await pad.rows())[overtime]!.payload, 0);
    await pad.edit({overtime: null, excluded: <String>[]});
    await pad.refresh();
    await restarted.refresh();
    expect((await restarted.rows())[overtime]!.payload, isNull);
    expect((await restarted.rows())[excluded]!.payload, isEmpty);
    expect(account.writes, 4);
  });

  test('concurrent changes are reviewed and do not replace each other', () async {
    final account = Account();
    final phone = PaySync('a', account, MemoryPrefs());
    final pad = PaySync('a', account, MemoryPrefs());
    await phone.edit({overtime: 47});
    await phone.refresh();
    await pad.refresh();
    await phone.edit({overtime: 50});
    await phone.refresh();
    await pad.edit({overtime: 55});
    await pad.refresh();
    expect(pad.status.value, PayStatus.conflict);
    expect(account.rows[overtime]!.payload, 50);
    expect((await pad.rows())[overtime]!.payload, 55);
    await pad.resolve(overtime, (await pad.rows())[overtime]!,
        pad.conflicts[overtime]!, keepLocal: true);
    await phone.refresh();
    expect((await phone.rows())[overtime]!.payload, 55);
  });

  test('lost acknowledgement is safe to retry', () async {
    final account = Account()..loseReply = true;
    final phone = PaySync('a', account, MemoryPrefs());
    await phone.edit({overtime: 25});
    await phone.refresh();
    expect(phone.status.value, PayStatus.pending);
    await phone.refresh();
    expect(phone.status.value, PayStatus.synced);
    expect(account.writes, 1);
  });

  test('saving during a slow upload keeps the newer edit', () async {
    final account = Account()..delay = Completer<void>();
    final phone = PaySync('a', account, MemoryPrefs());
    await phone.edit({overtime: 30});
    await account.started.future;
    await phone.edit({overtime: 60});
    account.delay!.complete();
    await phone.refresh();
    expect(account.rows[overtime]!.payload, 60);
    expect(phone.status.value, PayStatus.synced);
  });
}
