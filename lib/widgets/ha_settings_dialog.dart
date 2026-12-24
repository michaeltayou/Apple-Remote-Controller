import 'package:flutter/material.dart';

import '../state/remote_controller.dart';
import '../theme.dart';

/// Configure the optional Home Assistant integration (URL + long-lived
/// token + Apple TV entity id). Stored on the phone only.
Future<void> showHaSettingsDialog(
  BuildContext context,
  RemoteController controller,
) {
  return showDialog(
    context: context,
    builder: (_) => _HaSettingsDialog(controller: controller),
  );
}

class _HaSettingsDialog extends StatefulWidget {
  final RemoteController controller;

  const _HaSettingsDialog({required this.controller});

  @override
  State<_HaSettingsDialog> createState() => _HaSettingsDialogState();
}

class _HaSettingsDialogState extends State<_HaSettingsDialog> {
  late final TextEditingController _url;
  late final TextEditingController _token;
  late final TextEditingController _entity;
  late final TextEditingController _lampEntity;
  late final TextEditingController _yeelightEntity;
  late final TextEditingController _bedroomLightEntity;
  bool _testing = false;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.controller.ha.baseUrl);
    _token = TextEditingController(text: widget.controller.ha.token);
    _entity = TextEditingController(text: widget.controller.ha.entityId);
    _lampEntity =
        TextEditingController(text: widget.controller.ha.lampEntityId);
    _yeelightEntity =
        TextEditingController(text: widget.controller.ha.yeelightEntityId);
    _bedroomLightEntity = TextEditingController(
      text: widget.controller.ha.bedroomLightEntityId,
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _entity.dispose();
    _lampEntity.dispose();
    _yeelightEntity.dispose();
    _bedroomLightEntity.dispose();
    super.dispose();
  }

  Future<void> _save({bool test = false}) async {
    await widget.controller.setHaConfig(
      baseUrl: _url.text,
      token: _token.text,
      entityId: _entity.text,
      lampEntityId: _lampEntity.text,
      yeelightEntityId: _yeelightEntity.text,
      bedroomLightEntityId: _bedroomLightEntity.text,
    );
    if (!test) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final state = await widget.controller.ha.fetchState();
    final lamp = await widget.controller.ha.fetchLampState();
    final ye = await widget.controller.ha.fetchYeelight();
    final bedroom = await widget.controller.ha.fetchLight(
      widget.controller.ha.bedroomLightEntityId,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = state == null
          ? 'Failed — check URL, token and entity id.'
          : 'OK — TV: ${state.state}'
              '${state.appName != null ? ' · app: ${state.appName}' : ''}'
              '${state.sourceList.isNotEmpty ? ' · ${state.sourceList.length} apps' : ''}'
              '${lamp != null ? ' · lamp: $lamp' : ''}'
              '${ye != null ? ' · yeelight: ${ye.isOn ? 'on' : 'off'}' : ''}'
              '${bedroom != null ? ' · bedroom: ${bedroom.isOn ? 'on' : 'off'}' : ''}';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('Home Assistant'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Optional: read the TV state (on/off, current app, now playing, '
              'app list) from your always-on Home Assistant. Create a token '
              'in HA: profile → Long-Lived Access Tokens.',
              style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            _field(_url, 'URL', 'http://192.168.1.60:8123'),
            const SizedBox(height: 8),
            _field(_token, 'Long-lived access token', 'eyJhbGciOi…'),
            const SizedBox(height: 8),
            _field(_entity, 'Apple TV entity id', 'media_player.sejour_sejour'),
            const SizedBox(height: 8),
            _field(_lampEntity, 'Lamp switch entity id',
                'switch.salon_lampe_chambre_lampe'),
            const SizedBox(height: 8),
            _field(_yeelightEntity, 'Yeelight entity id',
                'light.yeelight_color_0x53646ee'),
            const SizedBox(height: 8),
            _field(_bedroomLightEntity, 'Bedroom light entity id',
                'light.lexman_bulb'),
            if (_testResult != null) ...[
              const SizedBox(height: 10),
              Text(
                _testResult!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _testResult!.startsWith('OK')
                      ? AppColors.online
                      : AppColors.offline,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton(
          onPressed: _testing ? null : () => _save(test: true),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accent,
            side: const BorderSide(color: AppColors.accent),
          ),
          child: _testing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save & Test'),
        ),
        FilledButton(
          onPressed: () => _save(),
          child: const Text('Save'),
        ),
      ],
    );
  }

  Widget _field(TextEditingController c, String label, String hint) {
    return TextField(
      controller: c,
      autocorrect: false,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: AppColors.textDim, fontSize: 13),
        filled: true,
        fillColor: AppColors.button,
        isDense: true,
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
