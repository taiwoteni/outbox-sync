import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:outbox_sync/outbox_sync.dart';

void main() => runApp(const ExampleApp());

/// The example app: shows the retry delays the package gives, for each kind of jitter.
class ExampleApp extends StatelessWidget {
  /// Creates the app. Pass a seeded [random] for repeatable delays in tests.
  const ExampleApp({super.key, this.random});

  /// The source of jitter; a fresh one when null.
  final Random? random;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'outbox_sync example',
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: SchedulePage(random: random),
  );
}

/// Lists the delays before each retry, and recomputes them on demand.
class SchedulePage extends StatefulWidget {
  /// Creates the page.
  const SchedulePage({super.key, this.random});

  /// The source of jitter; a fresh one when null.
  final Random? random;

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  static const attempts = 6;

  late final Random _random = widget.random ?? Random();
  Jitter _jitter = Jitter.equal;
  late List<Duration> _delays = _compute();

  List<Duration> _compute() =>
      Backoff(jitter: _jitter).schedule(attempts, _random);

  void _set(Jitter jitter) => setState(() {
    _jitter = jitter;
    _delays = _compute();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Retry schedule')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: SegmentedButton<Jitter>(
            segments: [
              for (final j in Jitter.values)
                ButtonSegment(value: j, label: Text(j.name)),
            ],
            selected: {_jitter},
            onSelectionChanged: (s) => _set(s.single),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final (i, d) in _delays.indexed)
                ListTile(
                  leading: CircleAvatar(child: Text('${i + 1}')),
                  title: Text('${d.inMilliseconds} ms'),
                  subtitle: const Text('before this retry'),
                ),
            ],
          ),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => _set(_jitter),
      icon: const Icon(Icons.refresh),
      label: const Text('Roll again'),
    ),
  );
}
