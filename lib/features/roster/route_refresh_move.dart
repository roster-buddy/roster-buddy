import '../../core/formatters/roster_date_format.dart';

/// Route refresh requests are sent directly to the manager for approval.
/// Selecting a date or opening the email never changes the roster.
class RouteRefreshMove {
  const RouteRefreshMove._();

  static const recipient = 'Jason.smith2@wmtrains.co.uk';

  static DateTime _day(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  static bool isSelectable(DateTime date, {
    required DateTime today,
    required DateTime original,
  }) {
    final day = _day(date);
    return day.weekday <= DateTime.friday &&
        !day.isBefore(_day(today)) && day != _day(original);
  }

  static DateTime firstSelectableDate(DateTime today, DateTime original) {
    var date = _day(today);
    while (!isSelectable(date, today: today, original: original)) {
      date = DateTime(date.year, date.month, date.day + 1);
    }
    return date;
  }

  static Uri email({
    required DateTime original,
    required DateTime proposed,
    required DateTime today,
    required String driverDetails,
  }) {
    if (!isSelectable(proposed, today: today, original: original)) {
      throw ArgumentError('Select a Monday–Friday date other than the original.');
    }
    final date = displayDate(original);
    final subject = 'Manager authorisation required - route refresh - $date';
    final body = 'Hi Jason,\n\n'
        'I have annual leave on $date, when my route refresh is rostered. '
        'Please can you authorise moving my route refresh to ${displayDate(proposed)}? '
        'Please confirm if this date is approved. My annual leave is to remain unchanged.\n\n'
        '$driverDetails';
    return Uri.parse('mailto:$recipient'
        '?subject=${Uri.encodeComponent(subject)}'
        '&body=${Uri.encodeComponent(body)}');
  }
}
