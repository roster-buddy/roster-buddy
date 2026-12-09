import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'smart_scan_result.dart';

@JS('rosterReadSearchableJobCardPdf')
external JSPromise<JSString> _readOriginal(JSUint8Array bytes);

Future<List<SmartScanResult>?> readSearchableJobCardPdf(Uint8List bytes) async {
  try {
    final encoded = await _readOriginal(bytes.toJS).toDart;
    final decoded = jsonDecode(encoded.toDart);
    if (decoded is! List || decoded.isEmpty) return null;
    return decoded.map((page) => SmartScanResult(
      fullText: page['fullText'] as String,
      lines: const [],
    )).toList(growable: false);
  } catch (_) {
    return null;
  }
}
