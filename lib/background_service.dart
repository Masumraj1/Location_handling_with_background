import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'app_config.dart';

const String _channelId = 'wagebook_location';
const int _notificationId = 777;
bool _bgConfigured = false;

Future<void> initializeBackgroundService() async {
  if (_bgConfigured) return;
  _bgConfigured = true;

  final service = FlutterBackgroundService();

  const channel = AndroidNotificationChannel(
    _channelId,
    'WageBook Location Tracking',
    description: 'Check-in থাকা অবস্থায় location tracking চলছে তা জানায়।',
    importance: Importance.low,
  );

  final notifications = FlutterLocalNotificationsPlugin();
  await notifications.initialize(
    const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    ),
  );

  await notifications
      .resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin
  >()
      ?.createNotificationChannel(channel);

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: false,
      isForegroundMode: true,
      notificationChannelId: _channelId,
      initialNotificationTitle: 'WageBook',
      initialNotificationContent: 'Location tracking চালু আছে',
      foregroundServiceNotificationId: _notificationId,
      foregroundServiceTypes: [AndroidForegroundType.location],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: false,
      onForeground: onStart,
      onBackground: onIosBackground,
    ),
  );
  print('✅ initializeBackgroundService done');
}

Future<void> startTracking() async {
  await initializeBackgroundService();
  final service = FlutterBackgroundService();
  final running = await service.isRunning();
  print('ℹ️ Service isRunning before start: $running');
  if (!running) {
    final started = await service.startService();
    print('🚀 service.startService(): $started');
  }
}

void stopTracking() {
  print('⏹️ stopTracking -> stopService');
  FlutterBackgroundService().invoke('stopService');
}

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  print('🟢 Background onStart started (stream mode)');

  StreamSubscription<Position>? subscription;
  bool busy = false;

  service.on('stopService').listen((_) async {
    print('🛑 stopService received');
    await subscription?.cancel();
    await service.stopSelf();
    print('🔴 Background service stopped');
  });

  final LocationSettings locationSettings = defaultTargetPlatform ==
      TargetPlatform.android
      ? AndroidSettings(
    accuracy: LocationAccuracy.medium,
    distanceFilter: 0,
    intervalDuration: AppConfig.gpsCheckInterval,
  )
      : const LocationSettings(
    accuracy: LocationAccuracy.medium,
    distanceFilter: 0,
  );

  subscription = Geolocator.getPositionStream(locationSettings: locationSettings)
      .listen(
        (Position pos) async {
      if (busy) return;
      busy = true;

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();

        final checkedIn = prefs.getBool(Keys.isCheckedIn) ?? false;
        if (!checkedIn) {
          print('🚫 checkedIn=false -> stopping stream & service');
          await subscription?.cancel();
          await service.stopSelf();
          return;
        }

        await prefs.setDouble(Keys.lastLat, pos.latitude);
        await prefs.setDouble(Keys.lastLng, pos.longitude);
        print('📍 Stream pos: ${pos.latitude}, ${pos.longitude}');

        final lastSentMs = prefs.getInt(Keys.lastSentAt) ?? 0;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final elapsed = nowMs - lastSentMs;

        if (elapsed < AppConfig.sendInterval.inMilliseconds) {
          print('⏳ Waiting ${((AppConfig.sendInterval.inMilliseconds - elapsed) / 1000).ceil()}s to send');
          return;
        }

        final ok = await ApiService.sendLocation(pos.latitude, pos.longitude);
        print('📤 Location synced=$ok: ${pos.latitude}, ${pos.longitude}');

        if (ok) {
          await prefs.setInt(Keys.lastSentAt, nowMs);
        }

        if (service is AndroidServiceInstance) {
          final t = DateTime.now();
          final hh = t.hour.toString().padLeft(2, '0');
          final mm = t.minute.toString().padLeft(2, '0');
          final ss = t.second.toString().padLeft(2, '0');
          service.setForegroundNotificationInfo(
            title: 'WageBook – Checked in',
            content: ok
                ? 'Location পাঠানো হয়েছে: $hh:$mm:$ss'
                : 'অফলাইন কিউতে সেভ হয়েছে ($hh:$mm:$ss)',
          );
        }
      } catch (e) {
        print('💥 Background stream error: $e');
      } finally {
        busy = false;
      }
    },
    onError: (e) => print('❌ Location stream error: $e'),
    cancelOnError: false,
  );
}