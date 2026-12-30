import 'dart:js_interop';

@JS('rosterCheckRelease')
external JSPromise<JSString> _check();

@JS('rosterInstallRelease')
external JSPromise<JSAny?> _install(String version);

@JS('location.reload')
external void _reload();

// Keep the JS interop call direct. Only a Dart function can be passed
// as the update dialog's restart callback.
void restartApp() => _reload();

Future<String> checkRelease() async => (await _check().toDart).toDart;

Future<void> installRelease(String version) async {
  await _install(version).toDart;
}
