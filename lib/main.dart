import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/lamp_screen.dart';
import 'screens/remote_screen.dart';
import 'screens/scanner_screen.dart';
import 'screens/yeelight_screen.dart';
import 'state/lamp_controller.dart';
import 'state/remote_controller.dart';
import 'state/yeelight_controller.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  // One shared HA client: configured once (TV tab settings), used by both
  // the TV state polling and the lamp state sync.
  final remoteController = RemoteController();
  final lampController = LampController(ha: remoteController.ha);
  final yeelightController = YeelightController(ha: remoteController.ha);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: remoteController),
        ChangeNotifierProvider.value(value: lampController),
        ChangeNotifierProvider.value(value: yeelightController),
      ],
      child: const AtvRemoteApp(),
    ),
  );
}

class AtvRemoteApp extends StatelessWidget {
  const AtvRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Apple TV Remote',
      debugShowCheckedModeBanner: false,
      theme: AppColors.dark(),
      home: const HomeShell(),
    );
  }
}

/// Bottom-tab shell: [TV] the Apple TV remote, [Lamp] the living-room lamp.
/// IndexedStack keeps both tabs alive (connections and scroll state persist).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  late final RemoteController _remote;
  late final LampController _lamp;

  @override
  void initState() {
    super.initState();
    _remote = context.read<RemoteController>();
    _lamp = context.read<LampController>();
    // Hardware volume keys: TV volume on the TV tab, lamp brightness on the
    // Lamp tab (routed here; capture enabled only when the target is live).
    _remote.service.onVolumeKey = (direction) {
      if (_tab == 0) {
        _remote.handleVolumeKey(direction);
      } else {
        _lamp.handleVolumeKey(direction);
      }
    };
    _remote.addListener(_syncVolumeCapture);
    _lamp.addListener(_syncVolumeCapture);
  }

  @override
  void dispose() {
    _remote.removeListener(_syncVolumeCapture);
    _lamp.removeListener(_syncVolumeCapture);
    super.dispose();
  }

  void _syncVolumeCapture() {
    final capture = (_tab == 0 && _remote.status == AtvStatus.connected) ||
        (_tab == 1 && _lamp.reachability == LampReachability.online);
    _remote.service.setVolumeKeyCapture(capture);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: const [
          TvTab(),
          LampScreen(),
          YeelightScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.accent.withValues(alpha: 0.25),
        selectedIndex: _tab,
        onDestinationSelected: (index) {
          setState(() => _tab = index);
          _syncVolumeCapture();
        },
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 12, color: AppColors.text),
        ),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.tv_outlined, color: AppColors.textDim),
            selectedIcon: Icon(Icons.tv, color: Colors.white),
            label: 'TV',
          ),
          NavigationDestination(
            icon: Icon(Icons.lightbulb_outline, color: AppColors.textDim),
            selectedIcon: Icon(Icons.lightbulb, color: Colors.white),
            label: 'Lamp',
          ),
          NavigationDestination(
            icon: Icon(Icons.palette_outlined, color: AppColors.textDim),
            selectedIcon: Icon(Icons.palette, color: Colors.white),
            label: 'Yeelight',
          ),
        ],
      ),
    );
  }
}

/// The TV tab: scanner (no session) or remote (in a session). A dropped
/// connection does NOT swap screens — the remote shows an in-place
/// reconnect overlay until the link is back.
class TvTab extends StatelessWidget {
  const TvTab({super.key});

  @override
  Widget build(BuildContext context) {
    final hasSession = context.select(
      (RemoteController c) => c.hasSession,
    );
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: hasSession
          ? const RemoteScreen(key: ValueKey('remote'))
          : const ScannerScreen(key: ValueKey('scanner')),
    );
  }
}
