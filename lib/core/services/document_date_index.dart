import '../models/parse_result.dart';
import '../models/document_type.dart';
import '../parser/parser_utils.dart';

class DocumentDateIndex {
  const DocumentDateIndex._();

  static List<DateTime> fromText(Iterable<String> pages) {
    final dates = <String, DateTime>{};
    for (final page in pages) {
      for (final date in ParserUtils.extractDates(page)) {
        dates[date.toIso8601String().substring(0, 10)] = date;
      }
    }
    return dates.values.toList()..sort();
  }

  static List<String> forResult(ParseResult? result) {
    if (result == null) return [];
    final dates = <String>{};
    void add(DateTime date) => dates.add(date.toIso8601String().substring(0, 10));
    void addRange(DateTime start, DateTime end, {bool Function(DateTime)? applies}) {
      if (end.isBefore(start) || end.difference(start).inDays > 3660) return;
      var day = DateTime(start.year, start.month, start.day);
      final last = DateTime(end.year, end.month, end.day);
      while (!day.isAfter(last)) {
        if (applies == null || applies(day)) add(day);
        day = DateTime(day.year, day.month, day.day + 1);
      }
    }
    // Job-card text can contain validity boundary dates on the wrong weekday.
    // Only the parsed cards determine which dates these documents apply to.
    if (result.documentType != DocumentType.jobCard) {
      result.identifiedDates.forEach(add);
    }
    for (final duty in result.duties) { add(duty.date); }
    for (final card in result.jobCards) {
      addRange(card.validFrom, card.validTo, applies: card.isValidOn);
    }
    for (final allocation in result.annualLeaveAllocations) {
      for (final period in allocation.periods) { addRange(period.startDate, period.endDate); }
    }
    return dates.toList()..sort();
  }
}
