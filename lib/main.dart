import 'package:flutter/material.dart';

import 'models/app_settings.dart';
import 'screens/library_screen.dart';
import 'services/storage_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MyNotesApp());
}

class MyNotesApp extends StatefulWidget {
  MyNotesApp({super.key, StorageService? storage})
    : storage = storage ?? StorageService();

  final StorageService storage;

  @override
  State<MyNotesApp> createState() => _MyNotesAppState();
}

class _MyNotesAppState extends State<MyNotesApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  AppSettings _settings = AppSettings();
  AppSettings _savedSettings = AppSettings();
  int _settingsRevision = 0;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _initSettings();
  }

  Future<void> _initSettings() async {
    try {
      final s = await widget.storage.loadSettings();
      if (!mounted) return;
      setState(() {
        _settings = _savedSettings = s;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  Future<void> _updateSettings(AppSettings next) async {
    final revision = ++_settingsRevision;
    setState(() => _settings = next);
    try {
      await widget.storage.saveSettings(next);
      // StorageService commits settings in submission order.
      _savedSettings = next;
    } catch (_) {
      if (!mounted || revision != _settingsRevision) return;
      setState(() => _settings = _savedSettings);
      _messenger.currentState?.showSnackBar(
        const SnackBar(
          content: Text('Settings could not be saved. Check device storage.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF4F46E5);
    return MaterialApp(
      scaffoldMessengerKey: _messenger,
      title: 'My Notes',
      debugShowCheckedModeBanner: false,
      themeMode: _settings.themeMode,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: seed,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
      ),
      home: _loaded
          ? LibraryScreen(
              storage: widget.storage,
              settings: _settings,
              onSettingsChanged: _updateSettings,
            )
          : const Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}
