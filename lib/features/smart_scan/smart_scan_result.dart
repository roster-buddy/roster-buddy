class SmartScanTextLine {
  const SmartScanTextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
}

class SmartScanResult {
  const SmartScanResult({
    required this.fullText,
    required this.lines,
    this.confidence,
    this.documentHeading = '',
    this.alternateText = '',
    this.timesheetRows = '',
    this.additionalReadings = const [],
    this.baseRosterRecovery = '',
  });

  final String documentHeading;
  final double? confidence;
  final String fullText;
  final String alternateText;
  final String timesheetRows;
  final List<String> additionalReadings;
  /// Private OCR evidence for recovery across pages of this one upload.
  final String baseRosterRecovery;
  final List<SmartScanTextLine> lines;

  bool get hasText => fullText.trim().isNotEmpty;
}
