import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/bedroom_light_screen.dart';
import 'screens/living_room_screen.dart';
import 'screens/remote_screen.dart';
import 'screens/scanner_screen.dart';
import 'state/lamp_controller.dart';
import 'state/bedroom_light_controller.dart';
import 'state/remote_controller.dart';
import 'state/yeelight_controller.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  // One shared HA client serves TV state and both HA-backed room lights.
  final remoteController = RemoteController();
  final lampController = LampController(ha: remoteController.ha);
  final yeelightController = YeelightController(ha: remoteController.ha);
  final bedroomLightController =
      BedroomLightController(ha: remoteController.ha);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: remoteController),
        ChangeNotifierProvider.value(value: lampController),
        ChangeNotifierProvider.value(value: yeelightController),
        ChangeNotifierProvider.value(value: bedroomLightController),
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

/// Bottom tabs: TV, the Living Room light hub, and the Bedroom.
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
  late final BedroomLightController _bedroom;

  @override
  void initState() {
    super.initState();
    _remote = context.read<RemoteController>();
    _lamp = context.read<LampController>();
    _bedroom = context.read<BedroomLightController>();
    // Hardware volume keys route to TV volume, living-room lamp brightness,
    // or bedroom bulb brightness according to the selected bottom tab.
    _remote.service.onVolumeKey = (direction) {
      if (_tab == 0) {
        _remote.handleVolumeKey(direction);
      } else {
        if (_tab == 1) {
          _lamp.handleVolumeKey(direction);
        } else {
          _bedroom.brightnessStep(direction == 'up' ? 1 : -1);
        }
      }
    };
    _remote.addListener(_syncVolumeCapture);
    _lamp.addListener(_syncVolumeCapture);
    _bedroom.addListener(_syncVolumeCapture);
  }

  @override
  void dispose() {
    _remote.removeListener(_syncVolumeCapture);
    _lamp.removeListener(_syncVolumeCapture);
    _bedroom.removeListener(_syncVolumeCapture);
    super.dispose();
  }

  void _syncVolumeCapture() {
    final capture = (_tab == 0 && _remote.status == AtvStatus.connected) ||
        (_tab == 1 && _lamp.reachability == LampReachability.online) ||
        (_tab == 2 && _bedroom.reachable);
    _remote.service.setVolumeKeyCapture(capture);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: const [
          TvTab(),
          LivingRoomScreen(),
          BedroomLightScreen(),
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
            label: 'Living',
          ),
          NavigationDestination(
            icon: Icon(Icons.bed_outlined, color: AppColors.textDim),
            selectedIcon: Icon(Icons.bed, color: Colors.white),
            label: 'Bedroom',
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
