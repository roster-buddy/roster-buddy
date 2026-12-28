import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

Future<File> _file(String key) async =>
    File('${(await getTemporaryDirectory()).path}/rb-${Uri.encodeComponent(key)}');

Future<void> writeCard(String key, Uint8List data) async {
  await (await _file(key)).writeAsBytes(data, flush: true);
}
Future<Uint8List?> readCard(String key) async {
  final file = await _file(key);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}
Future<void> deleteCard(String key) async {
  final file = await _file(key);
  if (await file.exists()) await file.delete();
}
