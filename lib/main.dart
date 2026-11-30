import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'app_config.dart';
import 'attendance_service.dart';
import 'background_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
  unawaited(_initAfterLaunch());
}

Future<void> _initAfterLaunch() async {
  try {
    await initializeBackgroundService().timeout(const Duration(seconds: 5));
    ApiService.startConnectivitySync();
    await AttendanceService.resumeIfCheckedIn().timeout(
      const Duration(seconds: 5),
    );
    unawaited(
      ApiService.syncAllPending().timeout(const Duration(seconds: 10)),
    );
  } catch (e) {
    debugPrint('Startup init error: $e');
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WageBook Demo',
      theme: ThemeData(colorSchemeSeed: Colors.green, useMaterial3: true),
      home: const AttendanceScreen(),
    );
  }
}

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen>
    with WidgetsBindingObserver {
  bool _checkedIn = false;
  bool _loading = false;
  int _pendingCount = 0;
  double? _lat;
  double? _lng;
  DateTime? _lastSent;
  Timer? _uiTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
    _uiTimer = Timer.periodic(
      const Duration(seconds: 10),
          (_) => _loadState(),
    );
  }

  @override
  void dispose() {
    _uiTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadState();
    }
  }

  String _intervalLabel(Duration d) {
    if (d.inSeconds < 60) {
      return '${d.inSeconds} সেকেন্ড';
    }
    return '${d.inMinutes} মিনিট';
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final ms = prefs.getInt(Keys.lastSentAt);
    final locQueue = prefs.getStringList(Keys.pendingLocations) ?? const [];
    final actQueue = prefs.getStringList(Keys.pendingActions) ?? const [];

    if (!mounted) return;
    setState(() {
      _checkedIn = prefs.getBool(Keys.isCheckedIn) ?? false;
      _lat = prefs.getDouble(Keys.lastLat);
      _lng = prefs.getDouble(Keys.lastLng);
      _lastSent = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
      _pendingCount = locQueue.length + actQueue.length;
    });
  }

  Future<void> _onPressed() async {
    final wasCheckedIn = _checkedIn;
    setState(() => _loading = true);

    final error = wasCheckedIn
        ? await AttendanceService.checkOut()
        : await AttendanceService.checkIn();

    await _loadState();
    if (!mounted) return;
    setState(() => _loading = false);

    final message =
        error ??
            (!wasCheckedIn
                ? 'Check-in সফল। Tracking চালু।'
                : 'Check-out সফল। Tracking বন্ধ।');

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final color = _checkedIn ? Colors.green : Colors.grey;

    return Scaffold(
      appBar: AppBar(title: const Text('WageBook Attendance')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              _checkedIn ? Icons.location_on : Icons.location_off,
              size: 72,
              color: color,
            ),
            const SizedBox(height: 12),
            Text(
              _checkedIn ? 'Checked In' : 'Checked Out',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            if (_checkedIn)
              Text(
                'Location active until check-out\n'
                    '(প্রতি ${_intervalLabel(AppConfig.sendInterval)} পর পর পাঠানো হয়)',
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 12),
            if (_pendingCount > 0)
              Text(
                'Pending offline items: $_pendingCount',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(height: 24),
            if (_lat != null && _lng != null)
              Text(
                'Last location:\n'
                    '${_lat!.toStringAsFixed(6)}, ${_lng!.toStringAsFixed(6)}',
                textAlign: TextAlign.center,
              ),
            if (_lastSent != null)
              Text(
                '\nLast sent: ${_lastSent!.toLocal()}',
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 32),
            FilledButton(
              onPressed: _loading ? null : _onPressed,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 18),
                backgroundColor: _checkedIn ? Colors.red : Colors.green,
              ),
              child: _loading
                  ? const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
                  : Text(
                _checkedIn ? 'CHECK OUT' : 'CHECK IN',
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}