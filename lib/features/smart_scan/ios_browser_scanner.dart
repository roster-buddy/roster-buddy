import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

const _channel = MethodChannel('roster_buddy/ios_browser_scanner');

/// Runs the checked-in browser OCR and PDF code inside a private WebKit page.
/// The only server address is loopback, with a hard-to-guess path; scanned
/// documents never go through this bridge over a remote or LAN connection.
class IosBrowserScanner {
  IosBrowserScanner._();

  static final _random = Random.secure();
  static HttpServer? _server;
  static Directory? _assetRoot;
  static Uri? _page;
  static Timer? _idleClose;
  static String? _inputId;
  static Uint8List? _input;
  static void Function(String, double?)? _progress;

  static String _token() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static Future<String> run(
    String method,
    Uint8List bytes, {
    String fileName = '',
    bool pdf = false,
    bool retryUpsideDown = false,
    bool detailedDailyReport = false,
    int? page,
    void Function(String, double?)? onProgress,
  }) async {
    if (_inputId != null)
      throw StateError('A document scan is already running.');
    final id = _token();
    _inputId = id;
    _input = bytes;
    _progress = onProgress;
    _idleClose?.cancel();
    try {
      final url = await _start();
      // A cancel while resources were loading must not begin a new scan.
      if (_inputId != id)
        throw StateError('Document processing was cancelled.');
      final output = await _channel
          .invokeMethod<String>('run', {
            'url': url.toString(),
            'id': id,
            'method': method,
            'fileName': fileName,
            'pdf': pdf,
            'retryUpsideDown': retryUpsideDown,
            'detailedDailyReport': detailedDailyReport,
            'page': page,
          })
          .timeout(
            const Duration(minutes: 6),
            onTimeout: () {
              cancel();
              throw TimeoutException('Document processing timed out.');
            },
          );
      if (_inputId != id) throw StateError('Document processing was cancelled.');
      if (output == null) throw StateError('The scanner returned no result.');
      return output;
    } finally {
      if (_inputId == id) {
        _input = null;
        _inputId = null;
        _progress = null;
        _queueClose();
      }
    }
  }

  static void cancel() {
    if (_inputId == null) return;
    _input = null;
    _inputId = null;
    _progress = null;
    // It is safe to discard WebKit entirely: the same browser engine runs
    // again in a fresh instance on the next request.
    unawaited(_close());
  }

  static Future<Uri> _start() async {
    final current = _page;
    if (current != null) return current;
    final id = _inputId;
    final root = await _channel.invokeMethod<String>('assetRoot');
    if (root == null) throw StateError('The scanner assets were not bundled.');
    if (_inputId != id) throw StateError('Document processing was cancelled.');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_inputId != id) {
      await server.close(force: true);
      throw StateError('Document processing was cancelled.');
    }
    _assetRoot = Directory(root);
    final page = Uri.http(
      '127.0.0.1:${server.port}',
      '/${_token()}/index.html',
    );
    _page = page;
    _server = server;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress' && call.arguments is Map) {
        final data = call.arguments as Map;
        if (data['id'] == _inputId && data['message'] is String) {
          final fraction = (data['fraction'] as num?)?.toDouble();
          _progress?.call(
            data['message'] as String,
            fraction == null || fraction < 0 ? null : fraction,
          );
        }
      }
    });
    server.listen((request) => unawaited(_serve(request, page)));
    return page;
  }

  static void _queueClose() {
    _idleClose?.cancel();
    _idleClose = Timer(const Duration(seconds: 15), () {
      if (_inputId == null) unawaited(_close());
    });
  }

  static Future<void> _close() async {
    _idleClose?.cancel();
    final server = _server;
    final page = _page;
    _server = null;
    _page = null;
    _assetRoot = null;
    if (server == null || page == null) return;
    // Notify before waiting for the socket so a new call can open its own page.
    final stop = _channel
        .invokeMethod<void>('close', page.toString())
        .catchError((_) {});
    await server.close(force: true);
    await stop;
  }

  static Future<void> _serve(HttpRequest request, Uri page) async {
    final response = request.response;
    try {
      final parts = request.uri.pathSegments;
      if (request.method != 'GET' ||
          request.headers.value(HttpHeaders.hostHeader) != page.authority ||
          parts.length < 2 ||
          parts.first != page.pathSegments.first) {
        response.statusCode = HttpStatus.notFound;
        return;
      }

      response.headers
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Cross-Origin-Resource-Policy', 'same-origin');
      if (parts.length == 3 && parts[1] == 'input') {
        final bytes = parts[2] == _inputId ? _input : null;
        if (bytes == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        response.headers.contentType = ContentType.binary;
        response.add(bytes);
        return;
      }

      final base = _assetRoot;
      final route = parts.skip(1).toList();
      final isEntry =
          route.length == 1 &&
          const {
            'index.html',
            'bridge.mjs',
            'roster_scanner.mjs',
          }.contains(route.single);
      final isVendor =
          route.length > 2 &&
          route[0] == 'scan_vendor' &&
          route.every(
            (part) =>
                part != '.' &&
                part != '..' &&
                RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(part),
          );
      if (base == null || (!isEntry && !isVendor)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final file = File('${base.path}/${route.join('/')}');
      if (!await file.exists()) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (route.last == 'index.html') {
        // All scripts and workers are bundled. WASM and its generated JS glue
        // run here; external destinations are explicitly disallowed.
        response.headers.set(
          'Content-Security-Policy',
          "default-src 'none'; script-src 'self' 'unsafe-eval' blob:; "
              "connect-src 'self' blob:; worker-src 'self' blob:; "
              "img-src 'self' data: blob:; font-src 'self' data:; "
              "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        );
      }
      response.headers.contentType = switch (route.last.split('.').last) {
        'html' => ContentType.html,
        'js' || 'mjs' => ContentType('text', 'javascript'),
        'wasm' => ContentType('application', 'wasm'),
        _ => ContentType.binary,
      };
      await response.addStream(file.openRead());
    } catch (_) {
      // Cancellation may close the local connection whilst it is streaming.
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }
}
