import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/timesheet_evidence_store.dart';

void main() {
  test('saved comparison retains parsed times, explicit code and conflicting readings', () {
    const evidence = TimesheetDayEvidence([
      (date: '2026-12-01', plannedOn: '08:00', plannedOff: '16:45',
        workedOn: '08:00', workedOff: '17:45', type: 'O'),
      (date: '2026-12-01', plannedOn: '08:00', plannedOff: '16:45',
        workedOn: '08:00', workedOff: '17:50', type: 'O?'),
    ], {(on: '08:00', off: '16:45')});
    final restored = TimesheetDayEvidence.fromJson(
        jsonDecode(jsonEncode(evidence.toJson())) as Map<String, dynamic>);
    expect(restored.rows, evidence.rows);
    expect(restored.planned, evidence.planned);
  });
  test('planned-only day survives storage without inventing overtime', () {
    const evidence = TimesheetDayEvidence([], {(on: '08:00', off: '17:45')});
    final restored = TimesheetDayEvidence.fromJson(
        jsonDecode(jsonEncode(evidence.toJson())) as Map<String, dynamic>);
    expect(restored.rows, isEmpty);
    expect(restored.planned.single.off, '17:45');
  });
}
