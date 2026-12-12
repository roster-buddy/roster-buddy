import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'ios_browser_scanner.dart';

Future<Uint8List> prepareCloudImage(Uint8List bytes, String name) async =>
    Platform.isIOS
    ? base64Decode(
        await IosBrowserScanner.run('prepareImage', bytes, fileName: name),
      )
    : bytes;

Future<Uint8List?> prepareCloudStamp(Uint8List bytes, String name) async =>
    Platform.isIOS
    ? base64Decode(
        await IosBrowserScanner.run('prepareStamp', bytes, fileName: name),
      )
    : null;
