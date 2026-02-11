import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
 

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  runApp(const GeneratorApp());
}

class GeneratorApp extends StatelessWidget {
  const GeneratorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Generator Tracker',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const GeneratorTrackerPage(),
    );
  }
}

class GeneratorEvent {
  GeneratorEvent({
    required this.timestamp,
    required this.type,
    this.sessionSeconds,
  });

  final DateTime timestamp;
  final String type;
  final int? sessionSeconds;

  factory GeneratorEvent.fromJson(Map<String, dynamic> json) {
    return GeneratorEvent(
      timestamp: DateTime.parse(json['timestamp'] as String),
      type: json['type'] as String,
      sessionSeconds: json['sessionSeconds'] as int?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timestamp': timestamp.toIso8601String(),
      'type': type,
      'sessionSeconds': sessionSeconds,
    };
  }
}

class GeneratorTrackerPage extends StatefulWidget {
  const GeneratorTrackerPage({super.key});

  @override
  State<GeneratorTrackerPage> createState() => _GeneratorTrackerPageState();
}

class _GeneratorTrackerPageState extends State<GeneratorTrackerPage> {
  static const String _kHiveBox = 'generator_tracker_box';
  static const String _kRunning = 'generator_running';
  static const String _kStartMillis = 'generator_start_millis';
  static const String _kAccumulatedSeconds = 'generator_accumulated_seconds';
  static const String _kEventsJson = 'generator_events_json';
  static const String _kLastOilChangeTotalSeconds =
      'generator_last_oil_change_total_seconds';
  static const String _kCurrentCylinderAccumulatedSeconds =
      'generator_current_cylinder_accumulated_seconds';
  static const String _kLegacyActiveCylinder = 'generator_active_cylinder';
  static const String _kLegacyCylinder1AccumulatedSeconds =
      'generator_cylinder_1_accumulated_seconds';
  static const String _kLegacyCylinder2AccumulatedSeconds =
      'generator_cylinder_2_accumulated_seconds';

  static const String _widgetIosName = 'GeneratorControlWidget';
  static const String _widgetAppGroup = 'group.com.example.gen_calculator';

  final DateFormat _dateFormat = DateFormat('dd.MM.yyyy HH:mm:ss');

  Timer? _ticker;
  StreamSubscription<Uri?>? _widgetClickSubscription;
  late final Box<dynamic> _box;

  bool _isRunning = false;
  DateTime? _currentStart;
  Duration _accumulated = Duration.zero;
  List<GeneratorEvent> _events = const [];
  int? _lastOilChangeTotalSeconds;
  int _currentCylinderAccumulatedSeconds = 0;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _widgetClickSubscription?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    _box = await Hive.openBox<dynamic>(_kHiveBox);
    await _loadState();
    await _initWidgetBridge();
    _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _isRunning) {
        setState(() {});
      }
    });
  }

  Future<void> _initWidgetBridge() async {
    try {
      await HomeWidget.setAppGroupId(_widgetAppGroup);
      _widgetClickSubscription = HomeWidget.widgetClicked.listen((uri) {
        if (uri == null) {
          return;
        }
        if (uri.host == 'toggle' || uri.path == '/toggle') {
          _toggleGenerator(source: 'widget');
        }
      });

      final Uri? launchUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (launchUri != null &&
          (launchUri.host == 'toggle' || launchUri.path == '/toggle')) {
        await _toggleGenerator(source: 'widget-initial');
      }

      await _pushDataToWidget();
    } catch (_) {
      // HomeWidget may be unavailable on non-iOS platforms.
    }
  }

  Future<void> _loadState() async {
    final bool running = (_box.get(_kRunning, defaultValue: false) as bool?) ?? false;
    final int accumulatedSeconds =
        (_box.get(_kAccumulatedSeconds, defaultValue: 0) as int?) ?? 0;
    final int? startMillis = _box.get(_kStartMillis) as int?;
    final dynamic rawEvents = _box.get(_kEventsJson, defaultValue: const <dynamic>[]);

    List<GeneratorEvent> parsedEvents = [];
    try {
      final List<dynamic> decoded = rawEvents as List<dynamic>;
      parsedEvents = decoded
          .whereType<Map>()
          .map((item) => GeneratorEvent.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (_) {
      parsedEvents = [];
    }

    setState(() {
      final int? currentCylinderStored =
          _box.get(_kCurrentCylinderAccumulatedSeconds) as int?;
      final int legacyActiveCylinder =
          (_box.get(_kLegacyActiveCylinder, defaultValue: 1) as int?) ?? 1;
      final int legacyCylinder1 =
          (_box.get(_kLegacyCylinder1AccumulatedSeconds, defaultValue: 0) as int?) ?? 0;
      final int legacyCylinder2 =
          (_box.get(_kLegacyCylinder2AccumulatedSeconds, defaultValue: 0) as int?) ?? 0;
      _isRunning = running;
      _accumulated = Duration(seconds: accumulatedSeconds);
      _currentStart =
          startMillis == null ? null : DateTime.fromMillisecondsSinceEpoch(startMillis);
      _events = parsedEvents;
      _lastOilChangeTotalSeconds = _box.get(_kLastOilChangeTotalSeconds) as int?;
      _currentCylinderAccumulatedSeconds =
          currentCylinderStored ?? (legacyActiveCylinder == 2 ? legacyCylinder2 : legacyCylinder1);
    });
  }

  Duration get _currentSession {
    if (!_isRunning || _currentStart == null) {
      return Duration.zero;
    }
    return DateTime.now().difference(_currentStart!);
  }

  Duration get _totalRuntime => _accumulated + _currentSession;

  Duration get _runtimeSinceOilChange {
    if (_lastOilChangeTotalSeconds == null) {
      return _totalRuntime;
    }
    final int deltaSeconds = _totalRuntime.inSeconds - _lastOilChangeTotalSeconds!;
    return deltaSeconds <= 0 ? Duration.zero : Duration(seconds: deltaSeconds);
  }

  Duration get _currentCylinderRuntime {
    final int liveSessionSeconds = _isRunning ? _currentSession.inSeconds : 0;
    return Duration(seconds: _currentCylinderAccumulatedSeconds + liveSessionSeconds);
  }

  Future<void> _toggleGenerator({String source = 'app'}) async {
    final DateTime now = DateTime.now();

    if (_isRunning && _currentStart != null) {
      final Duration session = now.difference(_currentStart!);
      final GeneratorEvent stopEvent = GeneratorEvent(
        timestamp: now,
        type: 'STOP ($source)',
        sessionSeconds: session.inSeconds,
      );

      setState(() {
        _accumulated += session;
        _currentCylinderAccumulatedSeconds += session.inSeconds;
        _isRunning = false;
        _currentStart = null;
        _events = [stopEvent, ..._events].take(200).toList();
      });
    } else {
      final GeneratorEvent startEvent = GeneratorEvent(
        timestamp: now,
        type: 'START ($source)',
      );

      setState(() {
        _isRunning = true;
        _currentStart = now;
        _events = [startEvent, ..._events].take(200).toList();
      });
    }

    await _saveState();
    await _pushDataToWidget();
  }

  Future<void> _saveState() async {
    await _box.put(_kRunning, _isRunning);
    await _box.put(_kAccumulatedSeconds, _accumulated.inSeconds);
    await _box.put(_kCurrentCylinderAccumulatedSeconds, _currentCylinderAccumulatedSeconds);

    if (_currentStart != null) {
      await _box.put(_kStartMillis, _currentStart!.millisecondsSinceEpoch);
    } else {
      await _box.delete(_kStartMillis);
    }

    final List<Map<String, dynamic>> serialized =
        _events.map((e) => e.toJson()).toList();
    await _box.put(_kEventsJson, serialized);

    if (_lastOilChangeTotalSeconds == null) {
      await _box.delete(_kLastOilChangeTotalSeconds);
    } else {
      await _box.put(_kLastOilChangeTotalSeconds, _lastOilChangeTotalSeconds!);
    }
  }

  Future<void> _recordOilChange({String source = 'app'}) async {
    final DateTime now = DateTime.now();
    final GeneratorEvent oilEvent = GeneratorEvent(
      timestamp: now,
      type: 'OIL CHANGE ($source)',
      sessionSeconds: _runtimeSinceOilChange.inSeconds,
    );

    setState(() {
      _lastOilChangeTotalSeconds = _totalRuntime.inSeconds;
      _events = [oilEvent, ..._events].take(200).toList();
    });

    await _saveState();
    await _pushDataToWidget();
  }

  Future<void> _replaceActiveCylinder({String source = 'app'}) async {
    final DateTime now = DateTime.now();

    int workedSeconds = _currentCylinderAccumulatedSeconds;
    if (_isRunning && _currentStart != null) {
      final Duration session = now.difference(_currentStart!);
      _accumulated += session;
      workedSeconds += session.inSeconds;
      _currentStart = now;
    }

    final GeneratorEvent replaceEvent = GeneratorEvent(
      timestamp: now,
      type: 'CYLINDER REPLACED ($source)',
      sessionSeconds: workedSeconds,
    );

    setState(() {
      _currentCylinderAccumulatedSeconds = 0;
      _events = [replaceEvent, ..._events].take(200).toList();
    });

    await _saveState();
    await _pushDataToWidget();
  }

  Future<void> _pushDataToWidget() async {
    try {
      await HomeWidget.saveWidgetData<bool>('generator_is_on', _isRunning);
      await HomeWidget.saveWidgetData<int>('generator_total_seconds', _totalRuntime.inSeconds);
      await HomeWidget.saveWidgetData<String>(
        'generator_last_event',
        _events.isEmpty ? '-' : _events.first.type,
      );
      await HomeWidget.saveWidgetData<String>(
        'generator_last_time',
        _events.isEmpty ? '-' : _dateFormat.format(_events.first.timestamp),
      );
      await HomeWidget.updateWidget(iOSName: _widgetIosName);
    } catch (_) {
      // Ignore widget sync failures on unsupported platforms.
    }
  }

  String _formatDuration(Duration duration) {
    final int hours = duration.inHours;
    final int minutes = duration.inMinutes.remainder(60);
    final int seconds = duration.inSeconds.remainder(60);
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  List<GeneratorEvent> get _cylinderReplacementEvents {
    return _events
        .where(
          (event) =>
              (event.type.startsWith('CYLINDER REPLACED') ||
                  event.type.startsWith('CYLINDER ')) &&
              event.sessionSeconds != null,
        )
        .toList();
  }

  Widget _buildControlScreen() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Поточний час роботи балона: ${_formatDuration(_currentCylinderRuntime)}'),
                  Text('Від останньої заміни масла: ${_formatDuration(_runtimeSinceOilChange)}'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _toggleGenerator,
                    icon: Icon(_isRunning ? Icons.power_settings_new : Icons.play_arrow),
                    label: Text(_isRunning ? 'Зупинити' : 'Запустити'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: _replaceActiveCylinder,
                    icon: const Icon(Icons.local_gas_station),
                    label: const Text('Замінити балон'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: _recordOilChange,
                    icon: const Icon(Icons.oil_barrel),
                    label: const Text('Записати заміну масла'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsScreen() {
    final List<GeneratorEvent> replacements = _cylinderReplacementEvents;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Загальний час роботи генератора: ${_formatDuration(_totalRuntime)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          Text('Історія заміни балонів', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Expanded(
            child: replacements.isEmpty
                ? const Center(child: Text('Ще немає замін балона'))
                : ListView.builder(
                    itemCount: replacements.length,
                    itemBuilder: (context, index) {
                      final GeneratorEvent event = replacements[index];
                      return ListTile(
                        leading: const Icon(Icons.local_gas_station, color: Colors.blue),
                        title: const Text('Заміна балона'),
                        subtitle: Text(_dateFormat.format(event.timestamp)),
                        trailing:
                            Text(_formatDuration(Duration(seconds: event.sessionSeconds!))),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_selectedTab == 0 ? 'Керування генератором' : 'Статистика'),
      ),
      body: _selectedTab == 0 ? _buildControlScreen() : _buildStatsScreen(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) {
          setState(() {
            _selectedTab = index;
          });
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.tune), label: 'Керування'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Статистика'),
        ],
      ),
    );
  }
}
