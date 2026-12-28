import 'dart:js_interop';

@JS('navigator.onLine')
external bool get networkAvailableFlag;

@JS('window.addEventListener')
external void _add(String event, JSFunction callback);
@JS('window.removeEventListener')
external void _remove(String event, JSFunction callback);

bool networkAvailable() => networkAvailableFlag;

void Function() watchNetwork(void Function() changed) {
  final listener = ((JSAny? event) => changed()).toJS;
  _add('online', listener);
  _add('offline', listener);
  return () {
    _remove('online', listener);
    _remove('offline', listener);
  };
}
