import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class WebPushBridge {
  static const _channel = MethodChannel('roster_buddy/native_push');
  static const _events = EventChannel('roster_buddy/native_push_events');
  static bool get supported => defaultTargetPlatform == TargetPlatform.iOS;
  static Stream<dynamic>? _taps;
  static Stream<dynamic> get taps => _taps ??= _events.receiveBroadcastStream();
  static Future<dynamic> takeTap() => _channel.invokeMethod<dynamic>('takeTap');

  static Future<Map<String, dynamic>> _state() async =>
      await _channel.invokeMapMethod<String, dynamic>('status') ?? {};

  static Future<Map<String, dynamic>> _request(
    String token, Map<String, dynamic> body,
  ) async {
    try {
      final result = await Supabase.instance.client.functions.invoke(
        'roster-push',
        headers: {'Authorization': 'Bearer $token'},
        body: body,
      );
      if (result.data is Map) {
        final resultMap = Map<String, dynamic>.from(result.data as Map);
        if (resultMap['error'] is String) throw StateError(resultMap['error'] as String);
        return resultMap;
      }
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw StateError(details['error'] as String);
      }
      rethrow;
    }
    throw StateError('The notification service returned an invalid response.');
  }

  static Future<Map<String, dynamic>> status(String user) async {
    if (!supported) return {'state': 'unsupported', 'message': 'Device notifications are unavailable.'};
    final state = await _state();
    if (state['permission'] == 'denied') {
      return {'state': 'denied', 'message': 'Notifications are off. Turn them on in iPhone Settings → Notifications → Roster Buddy.'};
    }
    if (user.isNotEmpty && state['user'] == user && state['deviceToken'] != null) {
      return {'state': 'enabled', 'message': 'Device notifications are enabled.'};
    }
    return {'state': 'available', 'message': 'Not enabled on this device.'};
  }

  static Future<void> _pending = Future.value();
  static Future<T> _serial<T>(Future<T> Function() work) {
    final result = _pending.then((_) => work());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<void> refreshRegistration(String token, String user) =>
      _serial(() => _refreshRegistration(token, user));

  static Future<void> _refreshRegistration(String token, String user) async {
    if (!supported || token.isEmpty || user.isEmpty) return;
    final state = await _state();
    if (state['user'] != user) return;
    if (state['permission'] == 'denied') {
      await _disable(token, user);
      return;
    }
    final current = await _channel.invokeMethod<String>('register');
    if (current == null) return;
    await _subscribe(token, user, current, state['deviceToken'] as String?, state['environment'] as String?);
  }

  static Future<void> _subscribe(String token, String user, String device, String? previous, String? environment) async {
    final result = await _request(token, {
      'action': 'subscribe_ios', 'deviceToken': device, 'previousDeviceToken': previous,
      'environment': environment,
    });
    if (result['subscribed'] != true) throw StateError('Couldn’t enable notifications. Try again.');
    // Do not restore an old account if the user signed out while the request was in flight.
    if (Supabase.instance.client.auth.currentUser?.id != user) {
      await _request(token, {'action': 'unsubscribe_ios', 'deviceToken': device, 'environment': environment});
      return;
    }
    await _channel.invokeMethod<void>('bind', {'user': user, 'deviceToken': device});
  }

  static Future<Map<String, dynamic>> enable(String token, String user) =>
      _serial(() => _enable(token, user));

  static Future<Map<String, dynamic>> _enable(String token, String user) async {
    if (!supported || user.isEmpty) return status(user);
    final previous = await _state();
    if (previous['user'] != null && previous['user'] != user) {
      throw StateError('This device is linked to another account. Sign into it to turn off notifications first.');
    }
    final device = await _channel.invokeMethod<String>('register');
    if (device == null) return status(user);
    await _subscribe(token, user, device, previous['deviceToken'] as String?, previous['environment'] as String?);
    return status(user);
  }

  static Future<Map<String, dynamic>> disable(String token, String user, {bool signOut = false}) =>
      _serial(() => _disable(token, user, signOut: signOut));

  static Future<Map<String, dynamic>> _disable(String token, String user, {bool signOut = false}) async {
    if (!supported) return status(user);
    final state = await _state();
    if (state['user'] == user || signOut) {
      final device = state['deviceToken'] as String?;
      // Explicit disable remains retryable if the server is unreachable. On sign-out
      // clear locally immediately; server notifications contain no roster details.
      if (signOut) await _channel.invokeMethod<void>('unbind');
      if (device != null && token.isNotEmpty && state['user'] == user) {
        final result = await _request(token, {'action': 'unsubscribe_ios', 'deviceToken': device, 'environment': state['environment']});
        if (result['unsubscribed'] != true) throw StateError('Couldn’t turn off notifications. Try again.');
      }
      if (!signOut) await _channel.invokeMethod<void>('unbind');
    }
    return status(user);
  }

  static Future<Map<String, dynamic>> test(String token) async {
    final state = await _state();
    final user = Supabase.instance.client.auth.currentUser?.id;
    final device = state['deviceToken'];
    if (user == null || user != state['user'] || device is! String) {
      throw StateError('Enable notifications on this device first.');
    }
    final result = await _request(token, {'action': 'test_ios', 'deviceToken': device, 'environment': state['environment']});
    return {
      'state': 'enabled',
      'message': result['testSent'] == true
          ? 'Test notification sent. It may take a few moments to arrive.'
          : 'Test notification queued. It may take a minute to arrive.',
    };
  }
}
