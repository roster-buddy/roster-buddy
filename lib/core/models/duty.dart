import 'duty_type.dart';
import 'roster_source.dart';

enum DutySpecialism {
  routeRefresh('Route refresh', DutyType.working),
  tractionTraining('Traction training', DutyType.training);

  const DutySpecialism(this.label, this.dutyType);
  final String label;
  final DutyType dutyType;

  String get noticeKey => switch (this) {
    routeRefresh => 'route_refresh',
    tractionTraining => 'traction_training',
  };

  static bool isRouteRefreshTurn(String? turn) =>
      const {'221', '222', '223', '224', '225', '226', 'RR'}
          .contains(turn?.trim().toUpperCase());

  bool matchesSheet(String? code, String? turn, String? type) {
    final amendment = code?.trim().toUpperCase();
    return switch (this) {
      routeRefresh => amendment == 'RR' ||
          (amendment != 'TT' && (type == 'working' || type == 'training') &&
              isRouteRefreshTurn(turn)),
      tractionTraining => amendment == 'TT',
    };
  }

  String remarksWith(String notes) =>
      notes.trim().isEmpty ? label : '$label\n${notes.trim()}';
}

class Duty {
  const Duty({
    required this.date,
    required this.source,
    required this.dutyType,
    this.turnNumber,
    this.bookOn,
    this.bookOff,
    this.rosteredMinutes,
    this.remarks,
    this.driverNumber,
    this.payrollNumber,
    this.driverName,
    this.depot,
    this.amendmentCode,
    this.mileage,
    this.pageNumber,
    this.rawText,
    this.historyKey,
    this.sourceDocumentId,
    this.historyAliasKeys = const [],
  });

  final DateTime date;
  final RosterSource source;
  final DutyType dutyType;

  String? get _baseClosure {
    if (source != RosterSource.baseRoster || date.month != 12) return null;
    return switch (date.day) {
      25 => 'Christmas Day',
      26 => 'Boxing Day',
      _ => null,
    };
  }

  String? get baseHolidayName =>
      dutyType == DutyType.publicHoliday ? _baseClosure : null;

  /// Apply only to a dated BASE shift. Actual rest days keep their RD status.
  Duty withBaseHoliday() {
    final holiday = _baseClosure;
    if (holiday == null || !dutyType.countsAsWorking) return this;

    // A new duty clears the shift, including times, minutes and job-card flags.
    return Duty(
      date: date,
      source: source,
      dutyType: DutyType.publicHoliday,
      remarks: holiday,
      driverNumber: driverNumber,
      payrollNumber: payrollNumber,
      driverName: driverName,
      depot: depot,
      pageNumber: pageNumber,
      historyKey: historyKey,
      sourceDocumentId: sourceDocumentId,
      historyAliasKeys: historyAliasKeys,
    );
  }

  /// Numeric roster turn, such as 201.
  ///
  /// Prefixes such as WO are removed before storage.
  final String? turnNumber;

  /// Keep the printed code for matching, history and job card lookups.
  static bool isSpareTurn(String? value) =>
      const {'217', '218', '219', '220', '616', '617', 'SP', 'SPARE'}.contains(value?.trim().toUpperCase());

  static bool isStandbyTurn(String? value) =>
      const {'9001', '9002', '9003', '9004', 'STANDBY'}
          .contains(value?.trim().toUpperCase());

  bool get isStandby => dutyType.countsAsWorking && isStandbyTurn(turnNumber);

  static bool isSafetyBriefTurn(String? value) =>
      const {'227', '228', '229', '230', 'BRIEF'}.contains(value?.trim().toUpperCase());

  bool get isSafetyBrief => dutyType.countsAsWorking && !isRouteRefresh &&
      (isSafetyBriefTurn(turnNumber) || amendmentCode?.trim().toUpperCase() == 'TS');

  bool get isSpare => dutyType.countsAsWorking && !isRouteRefresh && !isSafetyBrief &&
      (isSpareTurn(turnNumber) ||
          const {'SP', 'SPARE'}.contains(amendmentCode?.trim().toUpperCase()));

  String? get displayTurnNumber => isStandby ? 'Standby' : isRouteRefresh ? 'RR'
      : isSafetyBrief ? 'Brief' : isSpare ? 'Spare' : turnNumber?.trim();

  String? get displayTurnLabel {
    final label = displayTurnNumber;
    return label == null || label.isEmpty
        ? null
        : isStandby || isRouteRefresh || isSafetyBrief || isSpare ? label : 'Turn $label';
  }

  /// Times are stored in 24-hour HH:mm format.
  final String? bookOn;
  final String? bookOff;

  final int? rosteredMinutes;
  final String? remarks;

  /// Used by Base Rosters and Annual Leave Rosters.
  final String? driverNumber;

  /// Used by 10-Day, 7-Day and 48-Hour daily sheets.
  final String? payrollNumber;

  /// Driver name as printed on the source document.
  final String? driverName;

  final String? depot;

  /// Amendment or duty code printed on a daily sheet.
  ///
  /// Examples may include DI, TS, ALD, SP, LD or NDNA.
  final String? amendmentCode;

  final String? mileage;

  /// One-based source page number.
  final int? pageNumber;

  /// Original OCR row or cell text retained for review and troubleshooting.
  final String? rawText;

  /// Stable identity of one dated entry; never used to match a driver.
  final String? historyKey;

  /// Original uploaded document for a matched sheet row, not a history key.
  final String? sourceDocumentId;

  /// Existing rows represented by the same visible history card.
  final List<String> historyAliasKeys;

  static final RegExp _amendedTurn = RegExp(
    r'\bAmended\s*Turn\b',
    caseSensitive: false,
  );

  static bool hasAmendedMarker(String? text) =>
      _amendedTurn.hasMatch(text ?? '');

  bool get isAmendedTurn =>
      hasAmendedMarker(rawText) || hasAmendedMarker(remarks);

  DutySpecialism? get recordedSpecialism {
    final firstLine = remarks?.split('\n').first.trim();
    for (final specialism in DutySpecialism.values) {
      if (dutyType == specialism.dutyType && firstLine == specialism.label) {
        return specialism;
      }
    }
    return null;
  }

  DutySpecialism? get specialism => recordedSpecialism ??
      (dutyType.countsAsWorking &&
          DutySpecialism.routeRefresh.matchesSheet(
            amendmentCode, turnNumber, dutyType.name)
          ? DutySpecialism.routeRefresh
          : null);

  bool get isRouteRefresh => specialism == DutySpecialism.routeRefresh;

  String get notesWithoutSpecialism {
    final notes = remarks ?? '';
    if (recordedSpecialism == null) return notes;
    return notes.split('\n').skip(1).join('\n');
  }

  bool get isRestDayWorking =>
      dutyType.countsAsWorking &&
      (const {'RDW', 'RW'}.contains(amendmentCode?.trim().toUpperCase()) ||
          (remarks ?? '').toUpperCase().contains('(RDW)'));

  bool get hasTimes => bookOn != null && bookOff != null;

  bool get hasDriverIdentity =>
      (payrollNumber != null && payrollNumber!.trim().isNotEmpty) ||
      (driverNumber != null && driverNumber!.trim().isNotEmpty);

  /// Identifier used when matching a shared parsed record to an account.
  String? get matchingIdentifier {
    final payroll = payrollNumber?.trim();
    if (payroll != null && payroll.isNotEmpty) {
      return payroll;
    }

    final driver = driverNumber?.trim();
    if (driver != null && driver.isNotEmpty) {
      return driver;
    }

    return null;
  }

  /// Stable record key for duplicate detection.
  String get uniqueKey {
    return [
      _dateKey(date),
      source.name,
      payrollNumber?.trim() ?? '',
      driverNumber?.trim() ?? '',
      turnNumber?.trim() ?? '',
      bookOn?.trim() ?? '',
      bookOff?.trim() ?? '',
      amendmentCode?.trim().toUpperCase() ?? '',
    ].join('|');
  }

  Duty copyWith({
    DateTime? date,
    RosterSource? source,
    DutyType? dutyType,
    String? turnNumber,
    String? bookOn,
    String? bookOff,
    int? rosteredMinutes,
    String? remarks,
    String? driverNumber,
    String? payrollNumber,
    String? driverName,
    String? depot,
    String? amendmentCode,
    String? mileage,
    int? pageNumber,
    String? rawText,
    String? historyKey,
    String? sourceDocumentId,
    List<String>? historyAliasKeys,
  }) {
    return Duty(
      date: date ?? this.date,
      source: source ?? this.source,
      dutyType: dutyType ?? this.dutyType,
      turnNumber: turnNumber ?? this.turnNumber,
      bookOn: bookOn ?? this.bookOn,
      bookOff: bookOff ?? this.bookOff,
      rosteredMinutes: rosteredMinutes ?? this.rosteredMinutes,
      remarks: remarks ?? this.remarks,
      driverNumber: driverNumber ?? this.driverNumber,
      payrollNumber: payrollNumber ?? this.payrollNumber,
      driverName: driverName ?? this.driverName,
      depot: depot ?? this.depot,
      amendmentCode: amendmentCode ?? this.amendmentCode,
      mileage: mileage ?? this.mileage,
      pageNumber: pageNumber ?? this.pageNumber,
      rawText: rawText ?? this.rawText,
      historyKey: historyKey ?? this.historyKey,
      sourceDocumentId: sourceDocumentId ?? this.sourceDocumentId,
      historyAliasKeys: historyAliasKeys ?? this.historyAliasKeys,
    );
  }

  static String _dateKey(DateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');

    return '${value.year}-$month-$day';
  }
}
