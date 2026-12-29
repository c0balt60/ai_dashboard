import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../app/app_version.dart';
import '../../app/router.dart';
import '../../providers/backend_providers.dart';
import '../../providers/push_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/layout.dart';
import '../../widgets/page.dart';
import '../../widgets/status/status_visuals.dart';
import 'push_settings.dart';

/// Settings tab: PC connection, simulation, appearance and (on Android)
/// notifications, each a section of grouped blocks. Wide screens split the
/// sections into two independent columns.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  static const _appName = 'AI Dashboard';

  late final _urlController = TextEditingController(
    text: ref.read(settingsProvider).serverUrl,
  );
  late final _tokenController = TextEditingController(
    text: ref.read(settingsProvider).authToken,
  );
  bool _testing = false;
  bool _showToken = false;
  String? _urlError;

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Saves the URL and token fields. Returns false, flagging the URL field,
  /// when the URL isn't usable.
  bool _saveServer() {
    final notifier = ref.read(settingsProvider.notifier);
    try {
      notifier.setServerUrl(_urlController.text);
    } on FormatException catch (e) {
      setState(() => _urlError = e.message);
      return false;
    }
    notifier.setAuthToken(_tokenController.text);
    setState(() => _urlError = null);
    return true;
  }

  void _setMode(ConnectionMode mode) {
    if (mode == ConnectionMode.server && !_saveServer()) return;
    ref.read(settingsProvider.notifier).setConnectionMode(mode);
  }

  void _saveAndConnect() {
    if (!_saveServer()) return;
    FocusScope.of(context).unfocus();
    _snack(switch (ref.read(settingsProvider).connectionMode) {
      ConnectionMode.server => 'Saved. Connecting to your PC…',
      ConnectionMode.mock => 'Saved. Choose My PC to connect.',
    });
  }

  /// In PC mode, saves the fields first so the test uses what was typed.
  Future<void> _testConnection() async {
    final messenger = ScaffoldMessenger.of(context);
    final mode = ref.read(settingsProvider).connectionMode;
    if (mode == ConnectionMode.server && !_saveServer()) return;
    final target = switch (mode) {
      ConnectionMode.mock => 'the demo backend',
      ConnectionMode.server => 'your PC',
    };
    setState(() => _testing = true);
    String message;
    try {
      final rtt = await ref.read(backendProvider).ping();
      message = 'Connected to $target · ${rtt.inMilliseconds} ms';
    } catch (e) {
      message = 'Connection failed: $e';
    }
    if (!mounted) return;
    setState(() => _testing = false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final isServer = settings.connectionMode == ConnectionMode.server;
    final link = ref.watch(connectionStatusProvider).value?.visual(context);
    final testButton = FilledButton.tonalIcon(
      onPressed: _testing ? null : _testConnection,
      icon: _testing
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.network_ping),
      label: const Text('Test connection'),
    );

    final server = _SettingsSection(
      title: 'Server',
      children: [
        RadioGroup<ConnectionMode>(
          groupValue: settings.connectionMode,
          onChanged: (mode) => _setMode(mode!),
          child: const GroupedBlock(
            children: [
              RadioListTile(
                value: ConnectionMode.mock,
                title: Text('Demo data'),
                subtitle: Text('Built-in examples, no PC needed'),
              ),
              RadioListTile(
                value: ConnectionMode.server,
                title: Text('My PC'),
                subtitle: Text(
                  'The agents on your computer. Run the server there and '
                  'reach it through Tailscale.',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GroupedBlock(
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'PC URL',
                      hintText: 'https://my-pc.tailnet.ts.net',
                      errorText: _urlError,
                      errorMaxLines: 3,
                      hintMaxLines: 2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _tokenController,
                    obscureText: !_showToken,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Access token',
                      helperText: "The token in the server's config.json",
                      helperMaxLines: 3,
                      suffixIcon: IconButton(
                        tooltip: _showToken ? 'Hide token' : 'Show token',
                        icon: Icon(
                          _showToken ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () =>
                            setState(() => _showToken = !_showToken),
                      ),
                    ),
                    onSubmitted: (_) => _saveAndConnect(),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _saveAndConnect,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save'),
                      ),
                      testButton,
                    ],
                  ),
                ],
              ),
            ),
            if (isServer && link != null)
              ListTile(
                leading: Icon(link.icon, color: link.color),
                title: const Text('Connection status'),
                subtitle: Text(link.label),
              ),
          ],
        ),
      ],
    );

    final simulation = _SettingsSection(
      title: 'Simulation',
      children: [
        GroupedBlock(
          children: [
            SwitchListTile(
              title: const Text('Simulate live activity'),
              subtitle: const Text(
                'Mock agents make progress and finish or fail tasks on their '
                'own',
              ),
              value: settings.simulate,
              onChanged: notifier.setSimulate,
            ),
          ],
        ),
      ],
    );

    final appearance = _SettingsSection(
      title: 'Appearance',
      children: [
        RadioGroup<ThemeMode>(
          groupValue: settings.themeMode,
          onChanged: (mode) => notifier.setThemeMode(mode!),
          child: const GroupedBlock(
            children: [
              RadioListTile(
                value: ThemeMode.system,
                title: Text('System default'),
              ),
              RadioListTile(value: ThemeMode.light, title: Text('Light')),
              RadioListTile(value: ThemeMode.dark, title: Text('Dark')),
            ],
          ),
        ),
      ],
    );

    const notifications = _SettingsSection(
      title: 'Notifications',
      children: [PushSettings()],
    );

    const about = _SettingsSection(
      title: 'About',
      children: [
        GroupedBlock(
          children: [
            ListTile(
              title: Text(_appName),
              subtitle: Text('Version $appVersion (build $appBuildNumber)'),
            ),
          ],
        ),
      ],
    );

    return AppPage(
      title: 'Settings',
      onBack: Breakpoints.isDesktop(context)
          ? null
          : () => context.go(AppRoutes.dashboard),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < Breakpoints.wide) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      server,
                      if (!isServer) simulation,
                      appearance,
                      if (pushSupported) notifications,
                      about,
                    ],
                  );
                }
                // Two independent columns instead of a grid, so a tall card
                // never stretches its neighbour.
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [server, appearance],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!isServer) simulation,
                          if (pushSupported) notifications,
                          about,
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// A section header above the section's blocks.
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title, padding: const EdgeInsets.fromLTRB(20, 24, 4, 8)),
        ...children,
      ],
    );
  }
}
