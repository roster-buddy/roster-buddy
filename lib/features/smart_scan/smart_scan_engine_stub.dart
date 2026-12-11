import 'dart:typed_data';

import 'smart_scan_result.dart';

class SmartScanException implements Exception {
  const SmartScanException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SmartScanEngine {
  SmartScanEngine._();

  static void cancel() {}

  static Future<List<SmartScanResult>> recoverBaseRosterPages(List<SmartScanResult> pages) async => pages;

  static bool get isSupported => false;
  static bool get supportsBaseRosterPhotoGrid => false;

  static Future<SmartScanResult> recogniseImage({
    required Uint8List bytes,
    required String fileName,
    void Function(String, double?)? onProgress,
    bool detailedDailyReport = false,
    bool baseRoster = false,
  }) {
    throw const SmartScanException(
      'OCR is currently supported only on iPhone and Android.',
    );
  }

  static Future<List<SmartScanResult>> recognisePdf({
    required Uint8List bytes,
    required String fileName,
    void Function(String, double?)? onProgress,
    bool retryUpsideDown = false,
  }) {
    throw const SmartScanException(
      'PDF OCR is currently supported only on iPhone and Android.',
    );
  }
}
