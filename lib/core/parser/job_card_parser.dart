import '../models/document_type.dart';
import '../models/job_card.dart';
import '../models/parse_result.dart';
import '../models/parse_warning.dart';
import 'base_parser.dart';
import 'job_card_page_splitter.dart';
import 'parser_utils.dart';

class JobCardParser implements BaseParser {
  const JobCardParser({this.pageSplitter = const JobCardPageSplitter()});

  final JobCardPageSplitter pageSplitter;

  static final RegExp _turnCodePattern = RegExp(
    r'\bW[O0Q]\s*[-:]?\s*(\d{1,4})\b',
    caseSensitive: false,
  );

  static final RegExp _dayCodeLabelPattern = RegExp(
    r'\b(?:DAY(?:\s+CODE)?|DAYS|APPLIES)\b\s*[:\-]?\s*'
    r'(SUN|SU|SO|SAO|SX|T0|(?:M|T|W|TH|F|S)+(?:O|X)?)\b',
    caseSensitive: false,
  );

  static final RegExp _standaloneDayCodePattern = RegExp(
    r'\b(SUN|SU|SO|SAO|SX|T0|(?:M|T|W|TH|F|S)+(?:O|X))\b',
    caseSensitive: false,
  );

  static final RegExp _validityRangePattern = RegExp(
    r'(?:VALID(?:ITY)?(?:\s+FROM)?|FROM)\s*[:\-]?\s*'
    r'(\d{1,2}[\/.\-]\d{1,2}[\/.\-]\d{2,4})'
    r'\s*(?:TO|UNTIL|\-|–)\s*'
    r'(\d{1,2}[\/.\-]\d{1,2}[\/.\-]\d{2,4})',
    caseSensitive: false,
  );

  @override
  DocumentType get supportedType => DocumentType.jobCard;

  @override
  bool canParse(List<String> pageText) {
    if (pageText.isEmpty) {
      return false;
    }

    final String combined = pageText.join('\n').toUpperCase();

    return combined.contains('JOB CARD') ||
        _turnCodePattern.hasMatch(combined) ||
        (combined.contains('BOOK ON') &&
            combined.contains('BOOK OFF') &&
            combined.contains('VALID'));
  }

  @override
  Future<ParseResult> parse({required List<String> pageText}) async {
    final List<JobCard> cards = <JobCard>[];
    final List<ParseWarning> warnings = <ParseWarning>[];
    final Set<String> seenKeys = <String>{};

    for (int pageIndex = 0; pageIndex < pageText.length; pageIndex++) {
      final int pageNumber = pageIndex + 1;
      final String page = pageText[pageIndex].trim();

      final List<String> sections = pageSplitter.split(page);

      var complete = false;
      for (final String section in sections) {
        final JobCard? card = _parseCard(section, pageNumber: pageNumber);

        if (card == null) {
          continue;
        }

        complete = true;
        if (seenKeys.add(card.uniqueKey)) {
          cards.add(card);
        }
      }

      if (!complete) {
        warnings.add(
          ParseWarning(
            message:
                'No complete Job Card could be extracted from page $pageNumber. '
                '${_missingFields(page)} Tap to correct this Job Card.',
            pageNumber: pageNumber,
            severity: ParseWarningSeverity.blocking,
          ),
        );
      }
    }

    if (cards.isEmpty) {
      warnings.add(
        const ParseWarning(
          message:
              'No complete Job Cards containing a turn number, day code, '
              'validity dates and book-on/book-off times were detected.',
          severity: ParseWarningSeverity.blocking,
        ),
      );
    }

    return ParseResult(
      documentType: DocumentType.jobCard,
      jobCards: cards,
      pagesProcessed: pageText.length,
      recordsDetected: cards.length,
      warnings: warnings,
    );
  }

  String _missingFields(String page) {
    final missing = <String>[];
    if (!_turnCodePattern.hasMatch(page)) missing.add('turn number');
    if (_extractDayCode(page) == null) missing.add('day code');
    if (_extractValidityDates(page).length < 2) missing.add('validity dates');
    if (_extractBookOnAndOff(page).length < 2) missing.add('book-on/off times');
    return missing.isEmpty
        ? 'The scanned fields were split or inconsistent.'
        : 'Could not recognise: ${missing.join(', ')}.';
  }

  JobCard? _parseCard(String text, {required int pageNumber}) {
    final RegExpMatch? turnMatch = _turnCodePattern.firstMatch(text);

    if (turnMatch == null) {
      return null;
    }

    // The capture contains only the printed digits, not the depot prefix.
    final String? turnNumber = turnMatch.group(1);

    if (turnNumber == null || turnNumber.isEmpty) {
      return null;
    }

    final String originalTurnCode = 'WO$turnNumber';
    final String? dayCode = _extractDayCode(text);
    final List<DateTime> validityDates = _extractValidityDates(text);
    final List<String> times = _extractBookOnAndOff(text);

    if (dayCode == null || validityDates.length < 2 || times.length < 2) {
      return null;
    }

    final DateTime validFrom = validityDates.first;
    final DateTime validTo = validityDates[1];

    if (validTo.isBefore(validFrom)) {
      return null;
    }

    final String bookOn = times.first;
    final String bookOff = times[1];

    final int rosteredMinutes =
        _extractRosteredMinutes(text) ??
        ParserUtils.calculateDutyMinutes(bookOn, bookOff);

    return JobCard(
      turnNumber: turnNumber,
      originalTurnCode: originalTurnCode,
      dayCode: dayCode,
      planType: _extractPlanType(text),
      validFrom: validFrom,
      validTo: validTo,
      bookOn: bookOn,
      bookOff: bookOff,
      rosteredMinutes: rosteredMinutes,
      rawText: text,
      instructions: _extractInstructions(text),
      pageNumber: pageNumber,
    );
  }

  String? _extractDayCode(String text) {
    final RegExpMatch? labelled = _dayCodeLabelPattern.firstMatch(text);

    if (labelled != null) {
      return _normaliseDayCode(labelled.group(1));
    }

    final RegExpMatch? standalone = _standaloneDayCodePattern.firstMatch(text);

    if (standalone != null) {
      return _normaliseDayCode(standalone.group(1));
    }

    return null;
  }

  List<DateTime> _extractValidityDates(String text) {
    final RegExpMatch? range = _validityRangePattern.firstMatch(text);

    if (range != null) {
      final DateTime? first = ParserUtils.parseDate(range.group(1));
      final DateTime? second = ParserUtils.parseDate(range.group(2));

      if (first != null && second != null) {
        return <DateTime>[first, second];
      }
    }

    // Column OCR can put unrelated timetable text after the From date.
    const date = r'(\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4})\b';
    final from = RegExp(
      r'^\s*FROM[ \t]*[:\-]?\s*' + date,
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(text);
    final to = RegExp(
      r'^\s*TO[ \t]*[:\-]?\s*' + date,
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(text);
    final first = ParserUtils.parseDate(from?.group(1));
    final last = ParserUtils.parseDate(to?.group(1));
    if (first != null && last != null) return [first, last];

    return const <DateTime>[];
  }

  List<String> _extractBookOnAndOff(String text) {
    final RegExp bookOnPattern = RegExp(
      r'\b(?:BOOK[ \t]+)?ON[ \t]*[:\-]?\s*([0-2]?\d[:.]?[0-5]\d)',
      caseSensitive: false,
    );

    final RegExp bookOffPattern = RegExp(
      r'\b(?:BOOK[ \t]+)?OFF[ \t]*[:\-]?\s*([0-2]?\d[:.]?[0-5]\d)',
      caseSensitive: false,
    );

    final String? labelledBookOn = ParserUtils.normaliseTime(
      bookOnPattern.firstMatch(text)?.group(1),
    );

    final String? labelledBookOff = ParserUtils.normaliseTime(
      bookOffPattern.firstMatch(text)?.group(1),
    );

    if (labelledBookOn != null && labelledBookOff != null) {
      return <String>[labelledBookOn, labelledBookOff];
    }

    return const <String>[];
  }

  int? _extractRosteredMinutes(String text) {
    final RegExp pattern = RegExp(
      r'\b(?:ROSTERED\s*(?:HOURS?|TIME)|DUTY\s*LENGTH|HRS)'
      r'\s*[:\-]?\s*(\d{1,2}[:.]\d{2})',
      caseSensitive: false,
    );

    return ParserUtils.parseRosteredMinutes(pattern.firstMatch(text)?.group(1));
  }

  JobCardPlanType _extractPlanType(String text) {
    final String upper = text.toUpperCase();
    final String? headingPlan = RegExp(
      r'\b(VSTP|STP|LTP)[ \t]+W[O0Q][ \t]*[-:]?[ \t]*\d{1,4}\b',
    ).firstMatch(upper)?.group(1);

    if (headingPlan == 'VSTP' ||
        (headingPlan == null && upper.contains('VSTP'))) {
      return JobCardPlanType.vstp;
    }

    if (headingPlan == 'STP' ||
        (headingPlan == null && upper.contains('STP'))) {
      return JobCardPlanType.stp;
    }

    if (headingPlan == 'LTP' ||
        (headingPlan == null && upper.contains('LTP'))) {
      return JobCardPlanType.ltp;
    }

    return JobCardPlanType.unknown;
  }

  List<String> _extractInstructions(String text) {
    final List<String> lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);

    return lines
        .where((String line) {
          final String upper = line.toUpperCase();

          return !_turnCodePattern.hasMatch(line) &&
              !upper.startsWith('BOOK ON') &&
              !upper.startsWith('BOOK OFF') &&
              !upper.startsWith('VALID') &&
              !upper.startsWith('DAY CODE') &&
              upper != 'JOB CARD' &&
              upper != 'LTP' &&
              upper != 'STP' &&
              upper != 'VSTP';
        })
        .toList(growable: false);
  }

  String? _normaliseDayCode(String? value) {
    final String cleaned =
        value?.trim().replaceAll(RegExp(r'\s+'), '').toUpperCase().replaceAll('0', 'O') ?? '';

    if (cleaned.isEmpty) {
      return null;
    }

    return cleaned;
  }
}
