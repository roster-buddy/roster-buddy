import '../../core/models/document_type.dart';
import '../../core/models/duty.dart';
import '../../core/models/parse_result.dart';
import '../../core/parser/daily_amendment_parser.dart';
import '../../core/parser/parser_utils.dart';
import '../../core/services/printed_roster_identity.dart';
import 'smart_scan_page_text_reconstructor.dart';
import 'smart_scan_result.dart';

/// Keeps provider table rows when rebuilding word positions loses duty details.
/// Whole pages are selected; clocks are never guessed or joined across drivers.
class DailyScanText {
  DailyScanText._();

  static Set<String> _identities(String text) => RegExp(
    r'(?<![0-9])([0-9]{4})(?![0-9])\s+([A-Za-z]{2,5})\b',
  ).allMatches(text).map((m) => '${m[1]}|${m[2]!.toUpperCase()}').toSet();

  static Set<String> _payrolls(String text) => _identities(text)
      .map((identity) => identity.split('|').first)
      .toSet();

  static String _key(Duty duty) =>
      '${duty.date.toIso8601String()}|'
      '${PrintedRosterIdentity.payrollKey(duty.payrollNumber) ?? duty.payrollNumber}';

  static bool _agrees(Duty first, Duty second) =>
      first.bookOn == second.bookOn && first.bookOff == second.bookOff &&
      first.turnNumber == second.turnNumber && first.dutyType == second.dutyType;

  static int _blocking(ParseResult result) =>
      result.warnings.where((w) => w.preventsImport).length;

  /// Prefer the OCR reading that turns the printed payroll rows into the same
  /// number of parsed duties. A larger raw duty count is not automatically
  /// better: a broken name can otherwise split one printed row into a phantom
  /// extra duty while losing the real payroll number.
  static int _coverageScore(String text, ParseResult result) {
    final printed = _payrolls(text);
    final parsed = result.duties
        .map((duty) => duty.payrollNumber)
        .whereType<String>()
        .toSet();
    final matched = printed.intersection(parsed).length;
    final missing = printed.difference(parsed).length;
    final extras = parsed.difference(printed).length;
    return matched * 100 - missing * 100 - extras * 10 -
        _blocking(result) * 1000;
  }

  static bool _hasCompletePayrollOnlyRow(String text) => text
      .split(RegExp(r'\r?\n'))
      .any((line) =>
          RegExp(r'^\s*[0-9]{4}\s+[A-Za-z]{2,5}\b').hasMatch(line) &&
          RegExp(r'\b[0-2]?[0-9][;:][0-5][0-9]\b')
                  .allMatches(line)
                  .length >=
              2);

  static bool _commonDutiesAgree(ParseResult first, ParseResult second) {
    final secondByKey = {for (final duty in second.duties) _key(duty): duty};
    return first.duties.every((duty) {
      final other = secondByKey[_key(duty)];
      return other == null || _agrees(duty, other);
    });
  }

  static final _namedRow = RegExp(
    r"^\s*[:/\\|]*\s*((?:[0-9]{4}[A-Za-z]\s+)?[A-Za-z][A-Za-z .’'-]*?|[A-Za-z]\.?\s*>)\s+(\d{4})\s+([A-Za-z]{2,5})\b",
  );

  static bool _matchesInitial(String initial, String name) =>
      name.toUpperCase().startsWith('$initial ') ||
      name.toUpperCase().startsWith('$initial. ');

  static bool _restoresName(Duty original, Duty reread) {
    final initial = PrintedRosterIdentity.loneInitial(original.driverName);
    return initial != null &&
        _matchesInitial(initial, reread.driverName ?? '') &&
        original.depot == reread.depot &&
        original.amendmentCode == reread.amendmentCode &&
        original.rosteredMinutes == reread.rosteredMinutes &&
        _agrees(original, reread);
  }

  static bool _samePrintedName(String original, String reread) {
    final first = ParserUtils.normaliseWhitespace(original).toUpperCase();
    final second = ParserUtils.normaliseWhitespace(reread).toUpperCase();
    if (first == second) return true;

    // The initial and surname are printed in separate cells. OCR may omit
    // the initial in one reading, but two different initials are a conflict.
    final initials = RegExp(r'^[A-Z]{1,3}\.? ');
    return first.replaceFirst(initials, '') == second ||
        second.replaceFirst(initials, '') == first;
  }

  static String _recoverIncompleteRows(
    String primary,
    ParseResult original,
    List<ParseResult> retries,
  ) {
    if (retries.isEmpty) return primary;
    if (!original.hasBlockingWarnings || original.identifiedDates.length != 1) {
      return primary;
    }

    final datedRetries = retries.where(
      (retry) => retry.identifiedDates.length == 1 &&
          retry.identifiedDates.first == original.identifiedDates.first,
    );

    final lines = primary.split(RegExp(r'\r?\n'));
    final originalPayrolls = original.duties.map((duty) => duty.payrollNumber).toSet();
    final counts = <String, int>{};
    for (final line in lines) {
      final payroll = _namedRow.firstMatch(line)?[2];
      if (payroll != null) counts.update(payroll, (count) => count + 1, ifAbsent: () => 1);
    }

    for (var index = 0; index < lines.length; index++) {
      final row = _namedRow.firstMatch(lines[index]);
      final payroll = row?[2];
      if (row == null || counts[payroll] != 1 || originalPayrolls.contains(payroll)) {
        continue;
      }

      final candidates = <Duty>[];
      final initial = PrintedRosterIdentity.loneInitial(row[1]);
      // With no surname, only rescue a bare allocation. Never replace a
      // surviving turn, clock or another code based on just an initial.
      if (initial != null &&
          !RegExp(r'^ALLOC(?:\s+AMENDED TURN)?$').hasMatch(
            ParserUtils.normaliseWhitespace(lines[index].substring(row.end))
                .toUpperCase(),
          )) {
        continue;
      }
      var conflict = false;
      for (final retry in datedRetries) {
        final matches = retry.duties.where((duty) => duty.payrollNumber == payroll);
        if (matches.isEmpty) continue;
        if (matches.length != 1) {
          if (initial != null) conflict = true;
          continue;
        }
        final duty = matches.single;
        final candidate = _namedRow.firstMatch(duty.rawText ?? '');
        if (candidate != null &&
            (initial == null
                ? _samePrintedName(row[1]!, candidate[1]!)
                : _matchesInitial(initial, candidate[1]!) &&
                    duty.amendmentCode == 'ALLOC') &&
            candidate[3]!.toUpperCase() == row[3]!.toUpperCase() &&
            duty.turnNumber != null && duty.bookOn != null && duty.bookOff != null) {
          candidates.add(duty);
        } else if (initial != null) {
          conflict = true;
        }
      }
      if (conflict || candidates.isEmpty) continue;
      final duty = candidates.first;
      if (!candidates.every((candidate) =>
          _agrees(duty, candidate) &&
          (initial == null ||
              (duty.rosteredMinutes == candidate.rosteredMinutes &&
                  _samePrintedName(duty.driverName!, candidate.driverName!))) &&
          duty.amendmentCode == candidate.amendmentCode)) {
        continue;
      }

      // Any surviving clock must agree with the reread. Replace the whole
      // row so fields from different OCR readings cannot be combined.
      final clocks = RegExp(r'\b(?:[01]?\d|2[0-3])[:;][0-5]\d\b')
          .allMatches(lines[index])
          .map((match) => match[0]!.replaceAll(';', ':').padLeft(5, '0'));
      if (clocks.every((clock) => clock == duty.bookOn || clock == duty.bookOff)) {
        lines[index] = duty.rawText!;
      }
    }
    return lines.join('\n');
  }

  // The far-right Remarks cell can disappear from a perfectly readable
  // shift. Recover only an explicit marker for the same unique printed row.
  static String _keepAmendedTurns(
    String text,
    ParseResult selected,
    Iterable<ParseResult> readings,
  ) {
    if (selected.identifiedDates.length != 1) return text;
    final evidence = <String, List<Duty>>{};
    for (final reading in readings) {
      if (reading.identifiedDates.length != 1 ||
          reading.identifiedDates.single != selected.identifiedDates.single) {
        continue;
      }
      final byKey = <String, List<Duty>>{};
      for (final duty in reading.duties) {
        (byKey[_key(duty)] ??= []).add(duty);
      }
      for (final group in byKey.values) {
        if (group.length == 1 && group.single.isAmendedTurn) {
          (evidence[_key(group.single)] ??= []).add(group.single);
        }
      }
    }
    if (evidence.isEmpty) return text;
    final lines = text.split('\n');
    final positions = <String, List<int>>{};
    for (var i = 0; i < lines.length; i++) {
      final match = _namedRow.firstMatch(lines[i]);
      if (match != null) (positions[match[2]!] ??= []).add(i);
    }
    for (final duty in selected.duties) {
      final matches = evidence[_key(duty)];
      final indexes = positions[duty.payrollNumber];
      if (matches == null || indexes == null || indexes.length != 1 ||
          duty.isAmendedTurn || duty.turnNumber == null ||
          duty.bookOn == null || duty.bookOff == null || duty.depot == null ||
          duty.driverName == null ||
          selected.duties.where((d) => _key(d) == _key(duty)).length != 1) {
        continue;
      }
      final row = lines[indexes.single];
      if (ParserUtils.normaliseWhitespace(row) !=
          ParserUtils.normaliseWhitespace(duty.rawText ?? '')) continue;
      if (matches.any((d) =>
          d.driverName != null && _samePrintedName(duty.driverName!, d.driverName!) &&
          d.depot == duty.depot && d.amendmentCode == duty.amendmentCode &&
          d.rosteredMinutes == duty.rosteredMinutes && _agrees(duty, d))) {
        lines[indexes.single] = '${row.trimRight()} Amended Turn';
      }
    }
    return lines.join('\n');
  }

  static Future<List<String>> bestPages(
    List<SmartScanResult> pages, DocumentType type,
  ) async {
    final parser = DailyAmendmentParser(documentType: type);
    final selected = <String>[];
    for (final page in pages) {
      final rebuilt = SmartScanPageTextReconstructor.reconstruct(page);
      final retries = <ParseResult>[
        for (final text in {page.alternateText, ...page.additionalReadings})
          if (text.trim().isNotEmpty && text != page.fullText)
            await parser.parse(pageText: [text]),
      ];
      final rawNative = page.fullText;
      var nativeResult = await parser.parse(pageText: [rawNative]);
      final native = _recoverIncompleteRows(rawNative, nativeResult, retries);
      if (native != rawNative) {
        nativeResult = await parser.parse(pageText: [native]);
      }
      if (page.lines.isEmpty || native == rebuilt) {
        selected.add(_keepAmendedTurns(native, nativeResult, retries));
        continue;
      }
      var rebuiltText = rebuilt;
      var rebuiltResult = await parser.parse(pageText: [rebuiltText]);
      final rebuiltOriginallyHasDate =
          rebuiltResult.identifiedDates.isNotEmpty;
      // The enlarged positional pass often reads rows that the natural page
      // pass misses, but can crop away the report heading. Give that reading
      // the date already confirmed by the natural pass so it can contribute
      // safe, complementary payroll rows. This does not infer a date from the
      // device or filename.
      if (!rebuiltOriginallyHasDate &&
          nativeResult.identifiedDates.isNotEmpty) {
        final date = nativeResult.identifiedDates.first;
        final heading =
            'Report for ${date.day.toString().padLeft(2, '0')}/'
            '${date.month.toString().padLeft(2, '0')}/'
            '${(date.year % 100).toString().padLeft(2, '0')}';
        rebuiltText = '$heading\n$rebuilt';
        rebuiltResult = await parser.parse(pageText: [rebuiltText]);
      }
      final recovered = _recoverIncompleteRows(rebuiltText, rebuiltResult, retries);
      if (recovered != rebuiltText) {
        rebuiltText = recovered;
        rebuiltResult = await parser.parse(pageText: [rebuiltText]);
      }
      final nativeByKey = {for (final d in nativeResult.duties) _key(d): d};
      final nativeHasDate = nativeResult.identifiedDates.isNotEmpty;
      final datesAgree = rebuiltResult.identifiedDates.isNotEmpty &&
          nativeResult.identifiedDates.toSet().containsAll(rebuiltResult.identifiedDates) &&
          rebuiltResult.identifiedDates.toSet().containsAll(nativeResult.identifiedDates);
      final keepsIdentities = _identities(native).containsAll(_identities(rebuilt));
      final keepsReadDuties = rebuiltResult.duties.every((d) =>
          nativeByKey[_key(d)] != null && _agrees(d, nativeByKey[_key(d)]!));
      final improves = nativeResult.duties.length > rebuiltResult.duties.length &&
          _blocking(nativeResult) <= _blocking(rebuiltResult);
      // When both readings now parse, prefer the one retaining surnames
      // only if all duties agree and no other name would be lost.
      final restoresNames = keepsIdentities && keepsReadDuties &&
          nativeResult.duties.length == rebuiltResult.duties.length &&
          nativeByKey.length == nativeResult.duties.length &&
          _blocking(nativeResult) <= _blocking(rebuiltResult) &&
          rebuiltResult.duties.any((d) =>
              _restoresName(d, nativeByKey[_key(d)]!)) &&
          rebuiltResult.duties.every((d) {
            final other = nativeByKey[_key(d)]!;
            return d.driverName == other.driverName || _restoresName(d, other);
          });
      final nativeHasBetterCoverage =
          _coverageScore(native, nativeResult) >
              _coverageScore(rebuilt, rebuiltResult) &&
          _blocking(nativeResult) <= _blocking(rebuiltResult) &&
          _commonDutiesAgree(nativeResult, rebuiltResult);
      final nativePreservesPayrollOnlyRow =
          _hasCompletePayrollOnlyRow(native) &&
          _blocking(nativeResult) == 0 &&
          _commonDutiesAgree(nativeResult, rebuiltResult);
      // A daily roster cannot be imported without its report date. The
      // positional OCR reread can reconstruct the table well but occasionally
      // drops the heading entirely. Never let that undated reread replace a
      // cloud reading which retained a valid report date.
      final useNative = nativeHasDate &&
          (!rebuiltOriginallyHasDate ||
              (datesAgree &&
                  ((keepsIdentities && keepsReadDuties && improves) ||
                      restoresNames ||
                      nativeHasBetterCoverage ||
                      nativePreservesPayrollOnlyRow)));
      var choice = useNative ? native : rebuiltText;
      final choiceResult = useNative ? nativeResult : rebuiltResult;
      final otherResult = useNative ? rebuiltResult : nativeResult;
      final choicePayrolls = choiceResult.duties
          .map((duty) => PrintedRosterIdentity.payrollKey(duty.payrollNumber))
          .whereType<String>()
          .toSet();
      final complementaryRows = (nativePreservesPayrollOnlyRow
              ? const <Duty>[]
              : otherResult.duties)
          .where((duty) => !choicePayrolls.contains(
                PrintedRosterIdentity.payrollKey(duty.payrollNumber),
              ))
          .map((duty) => duty.rawText)
          .whereType<String>()
          .where((row) => row.trim().isNotEmpty)
          .toList();
      if (complementaryRows.isNotEmpty) {
        choice = '$choice\n${complementaryRows.join('\n')}';
      }
      final combined = complementaryRows.isEmpty
          ? choiceResult
          : await parser.parse(pageText: [choice]);
      selected.add(_keepAmendedTurns(choice, combined, [otherResult, ...retries]));
    }
    return selected;
  }
}
