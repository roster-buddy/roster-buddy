import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/core/services/duty_history_service.dart';
import 'package:roster_buddy/core/services/duty_resolver.dart';
import 'package:roster_buddy/core/services/roster_history_visibility.dart';

void main() {
  final date = DateTime(2026, 12, 18);
  Duty entry(RosterSource source, String key) => Duty(
    date: date, source: source, dutyType: DutyType.working, turnNumber: '123',
    historyKey: key,
  );

  test('hiding one 7-day version does not hide a lookalike or later 48-hour sheet', () {
    final sevenDay = entry(RosterSource.sevenDay, 'sheet:one:2026-12-18');
    final lookalike = entry(RosterSource.sevenDay, 'sheet:two:2026-12-18');
    final fortyEightHour =
        entry(RosterSource.fortyEightHour, 'sheet:three:2026-12-18');
    final base = entry(RosterSource.baseRoster, 'base:doc:activation:2026-12-18');
    final hidden = {sevenDay.historyKey!};
    final visible = DutyHistoryService.visibleCards(
      [sevenDay, lookalike, fortyEightHour, base], hidden,
    );
    expect(visible, [lookalike, fortyEightHour, base]);
    expect(DutyResolver().resolve(visible), fortyEightHour);
    final fallback = DutyHistoryService.visibleCards([sevenDay, base], hidden);
    expect(DutyResolver().resolve(fallback), base);
  });

  test('projected base is specific to the activation and the selected date', () {
    String? key(String activation, int day) =>
        RosterHistoryVisibility.recordKey('base', 'sheet:$activation', DateTime(2026, 12, day));
    expect(key('first', 18), isNot(key('first', 25)));
    expect(key('first', 18), isNot(key('second', 18)));
  });

  test('changed manual versions remain visible, existing archive duplicates are grouped', () {
    final manual1 = RosterHistoryVisibility.manualVersionKey(
      {'id': 'row', 'updated_at': '2026-12-18T13:15:00+01:00'}, date,
    )!;
    final archive1 = RosterHistoryVisibility.manualVersionKey(
      {'id': 'row', 'updated_at': '2026-12-18T12:15:00Z'}, date,
    )!;
    final archive2 = RosterHistoryVisibility.manualVersionKey(
      {'id': 'older-row', 'updated_at': '2026-12-18T12:00:00Z'}, date,
    )!;
    final manual2 = RosterHistoryVisibility.manualVersionKey(
      {'id': 'row', 'updated_at': '2026-12-18T12:16:00Z'}, date,
    )!;
    expect(manual1, archive1);
    final first = entry(RosterSource.manual, manual1);
    final archived = entry(RosterSource.manual, archive2);
    final cards = DutyHistoryService.visibleCards([first, archived], {});
    expect(cards.single.historyAliasKeys, [archive2]);
    final afterDelete = DutyHistoryService.visibleCards(
      [entry(RosterSource.manual, manual2), first, archived],
      {cards.single.historyKey!, ...cards.single.historyAliasKeys},
    );
    expect(afterDelete.single.historyKey, manual2);
  });
}
