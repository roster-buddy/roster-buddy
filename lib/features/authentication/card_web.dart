import 'dart:js_interop';
import 'dart:typed_data';

@JS('caches.open')
external JSPromise<_Cache> _open(String name);

extension type _Cache(JSObject _) implements JSObject {
  external JSPromise<JSAny?> put(String url, _Response response);
  external JSPromise<_Response?> match(String url);
  external JSPromise<JSBoolean> delete(String url);
}
@JS('Response')
extension type _Response._(JSObject _) implements JSObject {
  external _Response(JSUint8Array bytes);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

String _url(String key) => Uri.base.resolve('local-card/${Uri.encodeComponent(key)}').toString();
Future<_Cache> get _cache => _open('rb-duty-images-v1').toDart;
Future<void> writeCard(String key, Uint8List data) async {
  await (await _cache).put(_url(key), _Response(data.toJS)).toDart;
}
Future<Uint8List?> readCard(String key) async {
  final response = await (await _cache).match(_url(key)).toDart;
  if (response == null) return null;
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}
Future<void> deleteCard(String key) async {
  await (await _cache).delete(_url(key)).toDart;
}
