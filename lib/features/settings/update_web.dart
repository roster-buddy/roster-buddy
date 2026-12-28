import 'dart:js_interop';

@JS('rosterCheckRelease')
external JSPromise<JSString> _check();

@JS('rosterInstallRelease')
external JSPromise<JSAny?> _install(String version);

@JS('location.reload')
external void restartApp();

Future<String> checkRelease() async => (await _check().toDart).toDart;

Future<void> installRelease(String version) async {
  await _install(version).toDart;
}
