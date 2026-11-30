import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'app_config.dart';

class ApiService {
  static bool _syncing = false;
  static bool _connStarted = false;
  static StreamSubscription<List<ConnectivityResult>>? _connSub;

  /// নেটওয়ার্ক এলে জমে থাকা check-in/check-out ও location অটো পাঠাবে
  static void startConnectivitySync() {
    if (_connStarted) return;
    _connStarted = true;
    _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final hasNetwork = results.any((r) => r != ConnectivityResult.none);
      if (hasNetwork) {
        await syncAllPending();
      }
    });
  }

  static Future<void> checkIn(double lat, double lng) async {
    final payload = _body(lat, lng);
    final ok = await _post('/attendance/check-in', payload);
    if (!ok) {
      await _enqueueAction('/attendance/check-in', payload);
    }
  }

  static Future<void> checkOut(double lat, double lng) async {
    final payload = _body(lat, lng);
    final ok = await _post('/attendance/check-out', payload);
    if (!ok) {
      await _enqueueAction('/attendance/check-out', payload);
    }
  }

  /// লোকেশন কিউতে রাখে এবং সিরিয়ালি পাঠায়; ফেল করলে remaining-এ জমিয়ে রাখে
  static Future<bool> sendLocation(double lat, double lng) async {
    final prefs = await _prefs();
    final queue = prefs.getStringList(Keys.pendingLocations) ?? <String>[];
    queue.add(jsonEncode(_body(lat, lng)));
    await prefs.setStringList(Keys.pendingLocations, queue);

    return flushLocationQueue();
  }

  static Future<bool> flushLocationQueue() async {
    final prefs = await _prefs();
    final queue = prefs.getStringList(Keys.pendingLocations) ?? <String>[];
    if (queue.isEmpty) return true;

    final remaining = <String>[];
    bool failed = false;

    for (final item in queue) {
      if (failed) {
        remaining.add(item);
        continue;
      }
      final ok = await _post(
        '/attendance/location',
        jsonDecode(item) as Map<String, dynamic>,
      );
      if (!ok) {
        failed = true;
        remaining.add(item);
      }
    }

    await prefs.setStringList(Keys.pendingLocations, remaining);
    return !failed;
  }

  static Future<void> flushActionQueue() async {
    final prefs = await _prefs();
    final queue = prefs.getStringList(Keys.pendingActions) ?? <String>[];
    if (queue.isEmpty) return;

    final remaining = <String>[];
    bool failed = false;

    for (final item in queue) {
      if (failed) {
        remaining.add(item);
        continue;
      }
      final decoded = jsonDecode(item) as Map<String, dynamic>;
      final path = decoded['path'] as String;
      final body = decoded['body'] as Map<String, dynamic>;
      final ok = await _post(path, body);
      if (!ok) {
        failed = true;
        remaining.add(item);
      }
    }

    await prefs.setStringList(Keys.pendingActions, remaining);
  }

  static Future<void> syncAllPending() async {
    if (_syncing) return;
    _syncing = true;
    try {
      await flushActionQueue();
      await flushLocationQueue();
    } finally {
      _syncing = false;
    }
  }

  static Future<void> _enqueueAction(
      String path,
      Map<String, dynamic> body,
      ) async {
    final prefs = await _prefs();
    final queue = prefs.getStringList(Keys.pendingActions) ?? <String>[];
    queue.add(jsonEncode({'path': path, 'body': body}));
    await prefs.setStringList(Keys.pendingActions, queue);
  }

  static Map<String, dynamic> _body(double lat, double lng) {
    return {
      'latitude': lat,
      'longitude': lng,
      'recorded_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  static Future<bool> _post(String path, Map<String, dynamic> body) async {
    if (AppConfig.useMockApi) {
      debugPrint('MOCK POST $path -> $body');
      return true;
    }

    try {
      final prefs = await _prefs();
      final token = prefs.getString(Keys.token) ?? '';

      final res = await http
          .post(
        Uri.parse('${AppConfig.baseUrl}$path'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(body),
      )
          .timeout(const Duration(seconds: 20));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      debugPrint('API error on $path: $e');
      return false;
    }
  }

  static Future<SharedPreferences> _prefs() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    return p;
  }
}