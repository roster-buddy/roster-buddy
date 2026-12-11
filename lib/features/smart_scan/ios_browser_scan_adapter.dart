import 'dart:convert';
import 'dart:typed_data';

import 'ios_browser_scanner.dart';
import 'smart_scan_result.dart';

/// Decodes the browser scanner's unchanged result envelope on iOS.
Future<List<SmartScanResult>> scanWithIosBrowserEngine(
  Uint8List bytes,
  String fileName, {
  required bool pdf,
  bool retryUpsideDown = false,
  bool detailedDailyReport = false,
  void Function(String, double?)? onProgress,
}) async => decodeBrowserScanPages(
  await IosBrowserScanner.run(
    'recognise',
    bytes,
    fileName: fileName,
    pdf: pdf,
    retryUpsideDown: retryUpsideDown,
    detailedDailyReport: detailedDailyReport,
    onProgress: onProgress,
  ),
);

class BrowserScanFailure implements Exception {
  const BrowserScanFailure(this.message);
  final String message;
}

List<SmartScanResult> decodeBrowserScanPages(String encoded) {
  final decoded = jsonDecode(encoded);
  if (decoded is Map<String, dynamic>) {
    throw BrowserScanFailure(decoded['error'] as String);
  }
  return (decoded as List)
      .map((value) {
        final page = value as Map<String, dynamic>;
        return SmartScanResult(
          fullText: page['fullText'] as String,
          baseRosterRecovery: (page['baseRosterRecovery'] as String?) ?? '',
          alternateText: (page['alternateText'] as String?) ?? '',
          confidence: (page['confidence'] as num?)?.toDouble(),
          lines: (page['lines'] as List)
              .map((value) {
                final line = value as Map<String, dynamic>;
                return SmartScanTextLine(
                  text: line['text'] as String,
                  left: (line['left'] as num).toDouble(),
                  top: (line['top'] as num).toDouble(),
                  right: (line['right'] as num).toDouble(),
                  bottom: (line['bottom'] as num).toDouble(),
                );
              })
              .toList(growable: false),
        );
      })
      .toList(growable: false);
}

Future<List<SmartScanResult>> recoverIosBrowserScanPages(
  List<SmartScanResult> pages,
) async {
  final input = jsonEncode(
    pages
        .map(
          (page) => {
            'fullText': page.fullText,
            'baseRosterRecovery': page.baseRosterRecovery,
          },
        )
        .toList(),
  );
  final recovered = jsonDecode(
    await IosBrowserScanner.run(
      'recover',
      Uint8List.fromList(utf8.encode(input)),
    ),
  ) as List;
  return List.generate(pages.length, (index) {
    final page = pages[index];
    return SmartScanResult(
      fullText: (recovered[index] as Map)['fullText'] as String,
      lines: page.lines,
      confidence: page.confidence,
      documentHeading: page.documentHeading,
      alternateText: page.alternateText,
      additionalReadings: page.additionalReadings,
      baseRosterRecovery: page.baseRosterRecovery,
    );
  });
}
