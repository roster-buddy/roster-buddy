import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/roster/route_refresh_move.dart';

void main() {
  final today = DateTime(2026, 12, 5);
  final original = DateTime(2026, 12, 14);

  test('initial selection skips weekends and the original date', () {
    expect(RouteRefreshMove.firstSelectableDate(today, original),
        DateTime(2026, 12, 7));
    expect(RouteRefreshMove.firstSelectableDate(original, original),
        DateTime(2026, 12, 15));
  });

  test('only weekday dates from today other than the original can be selected', () {
    bool valid(DateTime date) => RouteRefreshMove.isSelectable(
        date, today: today, original: original);
    for (var day = 7; day <= 11; day++) {
      expect(valid(DateTime(2026, 12, day)), isTrue);
    }
    expect(valid(DateTime(2026, 12, 12)), isFalse);
    expect(valid(DateTime(2026, 12, 13)), isFalse);
    expect(valid(original), isFalse);
    expect(valid(DateTime(2026, 12, 4)), isFalse);
    expect(valid(DateTime(2026, 12, 15)), isTrue);
  });

  test('email is addressed to the configured manager and requests authorisation', () {
    final uri = RouteRefreshMove.email(original: original,
        proposed: DateTime(2026, 12, 15), today: today, driverDetails: 'Driver Number: 1234', recipient: 'manager@example.com');
    expect(uri.scheme, 'mailto');
    expect(uri.path.toLowerCase(), 'manager@example.com');
    expect(uri.queryParameters['body'], contains('Hi,'));
    expect(uri.queryParameters['body'], contains('15/12/2026'));
    expect(uri.queryParameters['body'], contains('authorise'));
    expect(uri.queryParameters['body'], contains('annual leave is to remain unchanged'));
    expect(() => RouteRefreshMove.email(original: original,
        proposed: DateTime(2026, 12, 12), today: today, driverDetails: '', recipient: 'manager@example.com'),
        throwsArgumentError);
  });
}
