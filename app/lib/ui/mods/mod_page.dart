import 'package:material_ui/material_ui.dart';

import '../../data/repositories/mods_repository.dart';
import '../../data/wire/mods.dart';
import '../theme/tokens.dart';
import 'blocks.dart';

/// One mod on one machine: what its collect prints, run when the page opens and on pull.
class ModPage extends StatefulWidget {
  const ModPage({
    super.key,
    required this.mods,
    required this.machineId,
    required this.machineName,
    required this.mod,
    this.options = const {},
  });

  final ModsBackend mods;

  /// The person's settings for it, passed to every run.
  final Map<String, String> options;
  final String machineId;
  final String machineName;
  final ModInfo mod;

  @override
  State<ModPage> createState() => _ModPageState();
}

class _ModPageState extends State<ModPage> {
  ModOutput? _out;
  ModException? _error;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run([String? arg]) async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final out = await widget.mods.run(
        widget.machineId,
        widget.mod.name,
        arg: arg,
        options: widget.options,
      );
      if (mounted) setState(() => _out = out);
    } on ModException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final out = _out;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.mod.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(
              widget.machineName,
              style: TextStyle(fontSize: 12, color: Tk.muted),
            ),
          ],
        ),
        bottom: _running && out != null
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: _run,
        child: ListView(
          padding: const EdgeInsets.all(Tk.s16),
          children: [
            if (error != null)
              _ErrorBox(error: error, onRetry: _run)
            else if (out == null)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (out.blocks.isEmpty)
              Text(
                'It printed nothing to show.',
                style: TextStyle(color: Tk.muted),
              )
            else
              ModBlocks(blocks: out.blocks, onArg: _run),
          ],
        ),
      ),
    );
  }
}

/// A mod's failure, said in its own space with a way to try again.
class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.error, required this.onRetry});

  final ModException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(error.describe, style: TextStyle(color: Tk.danger)),
      const SizedBox(height: Tk.s12),
      OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
    ],
  );
}
