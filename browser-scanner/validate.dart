// Consumes actual OCR output from Chromium and WebKit, then exercises the
// production row reconstruction, classification and amendment parser.
import 'dart:convert';
import 'dart:io';
import 'package:roster_buddy/core/services/printed_roster_identity.dart';
import 'package:roster_buddy/core/models/document_type.dart';
import 'package:roster_buddy/core/parser/daily_amendment_parser.dart';
import 'package:roster_buddy/core/parser/base_roster_parser.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/parser/document_classifier.dart';
import 'package:roster_buddy/features/smart_scan/smart_scan_page_text_reconstructor.dart';
import 'package:roster_buddy/features/smart_scan/smart_scan_result.dart';

Future<void> main() async {
  final fixtures = Directory('browser-scanner/.results')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList();
  if (fixtures.length != 6) {
    throw StateError('Expected photo and PDF OCR from both browsers');
  }
  for (final fixture in fixtures) {
    final pages = (jsonDecode(fixture.readAsStringSync()) as List).map((
      dynamic item,
    ) {
      final page = item as Map<String, dynamic>;
      return SmartScanResult(
        fullText: page['fullText'] as String,
        lines: (page['lines'] as List).map((dynamic item) {
          final line = item as Map<String, dynamic>;
          return SmartScanTextLine(
            text: line['text'] as String,
            left: (line['left'] as num).toDouble(),
            top: (line['top'] as num).toDouble(),
            right: (line['right'] as num).toDouble(),
            bottom: (line['bottom'] as num).toDouble(),
          );
        }).toList(),
      );
    }).toList();
    final text = SmartScanPageTextReconstructor.reconstructPages(pages);
    final type = const DocumentClassifier().classify(text);
    final portrait = fixture.path.contains('portrait');
    if (type !=
        (portrait
            ? DocumentType.sevenDayAmendment
            : DocumentType.fortyEightHourAmendment)) {
      throw StateError('Heading lost: ${fixture.path}');
    }
    final result = await DailyAmendmentParser(
      documentType: type,
    ).parse(pageText: text);
    if (!result.canImport ||
        result.duties.length != (portrait ? 32 : pages.length)) {
      throw StateError(
        'OCR did not produce complete duties in ${fixture.path}:\n${text.join("\n")}\n${result.warnings.map((w) => w.message).join("\n")}',
      );
    }
    if (portrait) {
      final linked = PrintedRosterIdentity.linkOwnRows(result.duties, {
        'payroll_number': '21910',
        'driver_number': '9999',
        'display_name': 'Alex Tester',
        'depot': 'Wolverhampton',
      });
      final own = linked.where((d) => d.payrollNumber == '21910').single;
      if (own.bookOn != '16:53' ||
          own.bookOff != '01:11' ||
          own.turnNumber != '213' ||
          own.date != DateTime(2026, 11, 5)) {
        throw StateError(
          'Portrait row did not reach the matching calendar correctly',
        );
      }
      stdout.writeln(
        'PASS wrapped portrait report → 32 records → matching full payroll and correct overnight shift',
      );
      continue;
    }
    for (var i = 0; i < result.duties.length; i++) {
      final d = result.duties[i];
      if (d.payrollNumber != '21910' ||
          d.bookOn != '04:25' ||
          d.bookOff != '12:58' ||
          d.date != DateTime(2026, 8, 3 + i) ||
          d.turnNumber != '${204 + i}') {
        throw StateError(
          'Wrong calendar record from ${fixture.path}: ${d.rawText}',
        );
      }
    }
    stdout.writeln(
      'PASS real browser OCR → parser → correct calendar records: ${fixture.path}',
    );
  }
  await validateBaseRosterPhotos();
}


Future<void> validateBaseRosterPhotos() async {
  final directory = Directory('browser-scanner/.results/base-roster');
  final files = directory.listSync().whereType<File>()
      .where((f) => f.path.endsWith('.json')).toList();
  if (files.length != 2 ||
      !files.any((f) => f.path.endsWith('chromium.json')) ||
      !files.any((f) => f.path.endsWith('webkit.json'))) {
    throw StateError('Missing full base roster OCR from either browser');
  }
  for (final file in files) {
    final fixture = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final expected = fixture['expected'] as List;
    final pages = (fixture['pages'] as List).map((item) {
      return SmartScanResult(fullText: item['fullText'] as String, lines: const []);
    }).toList();
    if (expected.length != 54 || pages.length != 2 ||
        (fixture['errors'] as List).isNotEmpty) {
      throw StateError('Incomplete full-roster OCR: ' + file.path);
    }
    final text = pages.map(SmartScanPageTextReconstructor.reconstructBaseRoster).toList();
    final start = DateTime(2026, 12, 13);
    for (final (own, partner, partnerFirst) in <(int, int?, bool)>[
      (1, null, false), (34, null, false),
      (2, 5, false), (2, 5, true),
    ]) {
      final result = await BaseRosterParser(
        commencementDate: start,
        rosterNumber: '7101',
        startWeekNumber: own,
        swapPartnerWeekNumber: partner,
        initialLine: partnerFirst ? BaseRosterInitialLine.swapPartner : BaseRosterInitialLine.driver,
      ).parse(pageText: text);
      if (!result.canImport || result.weeksDetected != 54 ||
          result.duties.length != 378 || result.warnings.isNotEmpty) {
        throw StateError('Base roster parser rejected ' + file.path + ': ' +
          result.warnings.map((w) => w.message).join('; '));
      }
      final byDate = {for (final d in result.duties) d.date: d};
      if (byDate.length != 378) throw StateError('Duplicate calendar dates');
      for (var week = 0; week < 54; week++) {
        final usePartner = partner != null && (week.isEven == partnerFirst);
        final line = ((usePartner ? (partner ?? own) : own) - 1 + week) % 54;
        final cells = expected[line]['cells'] as List;
        for (var day = 0; day < 7; day++) {
          final date = start.add(Duration(days: week * 7 + day));
          final duty = byDate[date];
          final cell = cells[day] as String;
          if (duty == null) throw StateError('Missing duty on $date');
          if (cell == 'No Duty') {
            if (duty.dutyType != DutyType.restDay || duty.hasTimes) {
              throw StateError('Incorrect rest day on $date');
            }
          } else {
            final parts = cell.split(' ');
            final hours = parts[2].split(':').map(int.parse).toList();
            if (duty.dutyType != DutyType.working ||
                duty.bookOn != parts[0] || duty.bookOff != parts[1] ||
                duty.turnNumber != parts[3] ||
                duty.rosteredMinutes != hours[0]*60 + hours[1]) {
              throw StateError('Wrong duty on $date: expected $cell');
            }
          }
        }
      }
    }
    stdout.writeln('PASS ' + file.path + ': full base roster OCR -> 378 calendar entries, rotation and mutual swap');
  }
}
