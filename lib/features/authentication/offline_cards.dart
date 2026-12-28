import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/services/job_card_service.dart';
import '../../core/services/pdf_page_renderer.dart'
    if (dart.library.js_interop) '../../core/services/pdf_page_renderer_web.dart';
import 'card_io.dart' if (dart.library.js_interop) 'card_web.dart';

String localDay(DateTime date) => date.toIso8601String().substring(0, 10);
Set<String> cardWindow(DateTime now) => {
  for (var i = 0; i < 7; i++) localDay(DateTime(now.year, now.month, now.day + i)),
};

String dutySignature(Duty duty) => jsonEncode([
  localDay(duty.date), duty.source.name, duty.dutyType.name, duty.turnNumber,
  duty.bookOn, duty.bookOff, duty.isAmendedTurn, duty.amendmentCode,
]);

Future<Uint8List?> savedImage(String uid, Duty duty) async {
  final day = localDay(duty.date);
  if (!cardWindow(DateTime.now()).contains(day)) return null;
  try {
    final prefs = await SharedPreferences.getInstance();
    final key = 'card_${uid}_$day';
    if (prefs.getStringList(key)?.first != dutySignature(duty)) return null;
    return await readCard(key);
  } catch (_) { return null; }
}

Future<bool> cacheCards(String uid, Map<String, Duty> duties, bool Function() active) async {
  final prefs = await SharedPreferences.getInstance();
  final prefix = 'card_${uid}_';
  final days = cardWindow(DateTime.now());
  final service = JobCardService();
  var complete = true;
  Future<void> remove(String key) async {
    await deleteCard(key);
    await prefs.remove(key);
  }
  for (final key in prefs.getKeys().where((k) => k.startsWith(prefix)).toList()) {
    final day = key.substring(prefix.length);
    final duty = duties[day];
    if (!days.contains(day) || duty == null ||
        prefs.getStringList(key)?.first != dutySignature(duty)) {
      await remove(key);
    }
  }
  final documents = <String, Uint8List>{};
  for (final day in days) {
    if (!active()) return false;
    final duty = duties[day];
    if (duty == null || !duty.dutyType.countsAsWorking ||
        (duty.turnNumber ?? '').trim().isEmpty) continue;
    final key = '$prefix$day';
    try {
      final match = await service.findMatchingJobCard(
        turnNumber: duty.turnNumber!, dutyDate: duty.date,
        bookOn: duty.bookOn, bookOff: duty.bookOff, amendedTurn: duty.isAmendedTurn,
      ).timeout(const Duration(seconds: 10));
      if (!active()) return false;
      if (match == null) {
        if (prefs.containsKey(key)) await remove(key);
        continue;
      }
      final page = match.jobCard.pageNumber ?? 1;
      final id = jsonEncode([match.documentId, match.storagePath, page]);
      if (prefs.getStringList(key)?.last == id && await readCard(key) != null) continue;
      if (prefs.containsKey(key)) await remove(key);
      final bytes = documents[match.documentId] ??= await service.downloadJobCard(match)
          .timeout(const Duration(seconds: 20));
      final image = match.originalFilename.toLowerCase().endsWith('.pdf')
          ? await const PdfPageRenderer().renderPage(Uint8List.fromList(bytes), page > 0 ? page : 1)
              .timeout(const Duration(seconds: 15))
          : bytes;
      if (!active()) return false;
      await writeCard(key, image);
      await prefs.setStringList(key, [dutySignature(duty), id]);
    } catch (_) { complete = false; }
  }
  return complete;
}
