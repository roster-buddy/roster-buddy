import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'ios_browser_scanner.dart';
import 'smart_scan_result.dart';

Future<List<SmartScanResult>?> readSearchableJobCardPdf(Uint8List bytes) async {
  if (!Platform.isIOS || bytes.isEmpty || bytes.length > 40 * 1024 * 1024)
    return null;
  try {
    final decoded = jsonDecode(
      await IosBrowserScanner.run('searchable', bytes),
    );
    if (decoded is! List || decoded.isEmpty) return null;
    return decoded
        .map(
          (page) => SmartScanResult(
            fullText: page['fullText'] as String,
            lines: const [],
          ),
        )
        .toList(growable: false);
  } catch (_) {
    return null;
  }
}
