import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/services/annual_leave_service.dart';

void main() {
  test('tracked requests put 31 December before 1 January with the right reminders', () {
    const december = {
      'leave_date': '2027-12-31',
      'scheduled_for': '2026-12-31T00:00:00Z',
    };
    const january = {
      'leave_date': '2028-01-01',
      'scheduled_for': '2027-01-01T00:00:00Z',
    };
    final rows = AnnualLeaveService.soonestAdvanceRequestsFirst(
      const [january, december],
    );
    expect(rows, [december, january]);
  });

  test('bell reminders use the earliest leave date across months and years', () {
    final rows = AnnualLeaveService.soonestAdvanceRequestsFirst(const [
      {'leave_date': '2028-03-01'},
      {'leave_date': '2027-12-31'},
      {'leave_date': '2028-02-29'},
      {'leave_date': '2027-11-30'},
    ]);
    expect(rows.map((row) => row['leave_date']), [
      '2027-11-30', '2027-12-31', '2028-02-29', '2028-03-01',
    ]);
  });
}
