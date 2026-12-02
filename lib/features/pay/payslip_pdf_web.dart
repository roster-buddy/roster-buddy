import 'dart:js_interop';
import 'dart:typed_data';

@JS('Blob')
extension type _PdfBlob._(JSObject _) implements JSObject {
  external _PdfBlob(JSArray<JSAny> parts, _BlobOptions options);
}

@JS()
@anonymous
extension type _BlobOptions._(JSObject _) implements JSObject {
  external _BlobOptions({JSString type});
}

@JS('URL.createObjectURL')
external JSString _createObjectUrl(_PdfBlob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

@JS('window.open')
external JSObject? _openWindow(JSString url, JSString target);

void openPayslipPdf(Uint8List bytes) {
  final blob = _PdfBlob(
    <JSAny>[bytes.toJS].toJS,
    _BlobOptions(type: 'application/pdf'.toJS),
  );
  final url = _createObjectUrl(blob);
  final window = _openWindow(url, '_blank'.toJS);
  if (window == null) {
    _revokeObjectUrl(url);
    throw StateError('Could not open the PDF tab');
  }
  Future<void>.delayed(const Duration(minutes: 1), () => _revokeObjectUrl(url));
}
