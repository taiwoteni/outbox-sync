import 'package:material_ui/material_ui.dart';

import 'device.dart';
import 'device_pane.dart';

/// The demo: two devices side by side, syncing through one server.
class DemoApp extends StatelessWidget {
  /// Creates the app over [devices].
  const DemoApp({super.key, required this.devices, required this.serverLabel});

  /// The devices to show, left to right.
  final List<DemoDevice> devices;

  /// Where the server is, for the subtitle.
  final String serverLabel;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'outbox_sync demo',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.indigo,
      brightness: Brightness.dark,
    ),
    home: Scaffold(
      appBar: AppBar(
        title: const Text('outbox_sync demo'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Two devices, one server ($serverLabel). Turn a network off, '
                'edit the same task on both, then turn it back on.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final panes = [
            for (final d in devices) Expanded(child: DevicePane(device: d)),
          ];
          return constraints.maxWidth >= 720
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _between(panes, const VerticalDivider(width: 1)),
                )
              : Column(children: _between(panes, const Divider(height: 1)));
        },
      ),
    ),
  );

  static List<Widget> _between(List<Widget> items, Widget divider) => [
    for (final (i, item) in items.indexed) ...[if (i > 0) divider, item],
  ];
}
