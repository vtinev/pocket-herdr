import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/models/machine_profile.dart';
import '../../data/repositories/machines_repository.dart';
import '../../data/services/backends_found.dart';
import '../../data/services/link.dart';
import '../ai/ai.dart';
import '../shell/hold_button.dart';
import '../theme/tokens.dart';
import 'backend_icon.dart';
import 'machine_form_view_model.dart';
import 'wsl_help.dart';

/// Add or edit a machine: fields, a sign-in method, Test, Save.
class MachineForm extends StatefulWidget {
  const MachineForm({super.key, required this.viewModel});

  final MachineFormViewModel viewModel;

  @override
  State<MachineForm> createState() => _MachineFormState();
}

class _MachineFormState extends State<MachineForm> {
  late final _name = TextEditingController(text: vm.name);
  late final _host = TextEditingController(text: vm.host);
  late final _port = TextEditingController(text: vm.portText);
  late final _user = TextEditingController(text: vm.user);
  late final _jump = TextEditingController(text: vm.jumpHost);
  late final _session = TextEditingController(text: vm.hcSession);
  late final _password = TextEditingController(text: vm.password);
  late final _key = TextEditingController(text: vm.privateKeyText);
  bool _triedToSave = false;

  MachineFormViewModel get vm => widget.viewModel;

  @override
  void dispose() {
    for (final c in [
      _name,
      _host,
      _port,
      _user,
      _jump,
      _session,
      _password,
      _key,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _error(MachineField f) => _triedToSave ? vm.errorFor(f) : null;

  Future<void> _save() async {
    setState(() => _triedToSave = true);
    final saved = await vm.save();
    if (saved != null && mounted) {
      Navigator.of(context).pop(saved);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(vm.editing == null ? 'Add a machine' : 'Edit machine'),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                const Key('field-name'),
                _name,
                'Name',
                (v) => vm.name = v,
                MachineField.name,
              ),
              _field(
                const Key('field-host'),
                _host,
                'Address',
                (v) => vm.host = v,
                MachineField.host,
                keyboard: TextInputType.url,
              ),
              _field(
                const Key('field-port'),
                _port,
                'Port',
                (v) => vm.portText = v,
                MachineField.port,
                keyboard: TextInputType.number,
              ),
              _field(
                const Key('field-user'),
                _user,
                'User',
                (v) => vm.user = v,
                MachineField.user,
              ),
              const SizedBox(height: 8),
              SegmentedButton<AuthMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: AuthMode.generate,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('New key'),
                    ),
                  ),
                  ButtonSegment(
                    value: AuthMode.importKey,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Import'),
                    ),
                  ),
                  ButtonSegment(
                    value: AuthMode.password,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Password'),
                    ),
                  ),
                ],
                selected: {vm.mode},
                onSelectionChanged: (s) => vm.useAuth(s.first),
              ),
              const SizedBox(height: 8),
              ..._auth(),
              if (_error(MachineField.auth) case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    e,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              _field(
                const Key('field-jump'),
                _jump,
                'Jump host (optional)',
                (v) => vm.jumpHost = v,
                MachineField.jumpHost,
              ),
              _field(
                const Key('field-session'),
                _session,
                'herdr-core session',
                (v) => vm.hcSession = v,
                MachineField.hcSession,
              ),
              const SizedBox(height: 8),
              Text(
                'Agents from',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              BackendChoice(
                key: const Key('backend-choice'),
                selected: vm.backend,
                onChanged: vm.chooseBackend,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                key: const Key('test-button'),
                onPressed: vm.testing ? null : vm.runTest,
                child: Text(vm.testing ? 'Testing…' : 'Test connection'),
              ),
              for (final s in vm.testSteps) _StepRow(s),
              if (vm.testFailureText case final text?) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(text),
                ),
                if (vm.testFailureDetail case final d? when d.isNotEmpty)
                  Text(d, style: Theme.of(context).textTheme.bodySmall),
              ],
              WslHelp(
                key: ValueKey(vm.testFailure == LinkFailure.unreachable),
                initiallyOpen: vm.testFailure == LinkFailure.unreachable,
              ),
              if (vm.found case final f?) _found(f),
              if (vm.keyChange case final change?) _keyChange(change),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('save-button'),
                onPressed: _save,
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What the Test found, and what to choose: proposed, never switched for the person.
  Widget _found(BackendsFound f) {
    final proposal = f.proposal;
    return Padding(
      key: const Key('found'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(MachineFormViewModel.foundText(f)),
          if (vm.backend == MachineBackend.ovchar)
            if (MachineFormViewModel.ovcharLogoutText(f) case final t?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  t,
                  key: const Key('ovchar-logout'),
                  style: TextStyle(
                    color: f.ovcharLogout == 'keeps'
                        ? Tk.textSoft
                        : Tk.attention,
                  ),
                ),
              ),
          if (proposal == null)
            const Text('Or install tmux and start it, then choose tmux.')
          else if (proposal != vm.backend)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('use-proposal'),
                onPressed: () => vm.chooseBackend(proposal),
                child: Text('Use ${proposal.label.toLowerCase()}'),
              ),
            ),
        ],
      ),
    );
  }

  /// Both keys in full, a warning, and a hold to trust the new one.
  Widget _keyChange(KeyChange change) {
    const mono = TextStyle(fontFamily: Tk.fontMono);
    final muted = TextStyle(color: Tk.muted);
    return Padding(
      key: const Key('key-change'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            change.jump
                ? "The jump host's key changed"
                : "The machine's key changed",
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text('Was', style: muted),
          SelectableText(change.pinned, key: const Key('key-was'), style: mono),
          const SizedBox(height: 4),
          Text('Now', style: muted),
          SelectableText(
            change.presented,
            key: const Key('key-now'),
            style: mono,
          ),
          const SizedBox(height: 8),
          const Text(
            'Trust it only if you know why it changed, such as a reinstall.',
          ),
          const SizedBox(height: 8),
          HoldButton(
            key: const Key('trust-key'),
            label: 'Trust the new key',
            enabled: vm.canTrustNewKey,
            onFire: vm.trustNewKey,
          ),
          if (!vm.canTrustNewKey && !vm.trusting)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Test again', style: muted),
            ),
        ],
      ),
    );
  }

  List<Widget> _auth() => switch (vm.mode) {
    AuthMode.password => [
      _field(
        const Key('field-password'),
        _password,
        'Password',
        (v) => vm.password = v,
        null,
        obscure: true,
      ),
    ],
    AuthMode.importKey => [
      TextField(
        key: const Key('field-key'),
        controller: _key,
        minLines: 3,
        maxLines: 6,
        onChanged: (v) => vm.privateKeyText = v,
        decoration: const InputDecoration(
          labelText: 'Private key (paste it here)',
        ),
      ),
    ],
    AuthMode.generate => [
      FilledButton.tonal(
        key: const Key('generate-button'),
        onPressed: vm.generateKey,
        child: Text(
          vm.publicKeyLine == null ? 'Generate a key' : 'Generate another',
        ),
      ),
      if (vm.publicKeyLine case final line?) ...[
        const SizedBox(height: 8),
        const Text('Add this line to ~/.ssh/authorized_keys on the machine:'),
        SelectableText(line, key: const Key('public-key')),
        TextButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: line)),
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
        ),
      ],
    ],
  };

  Widget _field(
    Key key,
    TextEditingController c,
    String label,
    ValueChanged<String> onChanged,
    MachineField? field, {
    TextInputType? keyboard,
    bool obscure = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: key,
        controller: c,
        keyboardType: keyboard,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          errorText: field == null ? null : _error(field),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.progress);

  final TestProgress progress;

  static const _labels = {
    TestStep.connect: 'Connect',
    TestStep.install: 'Install helper',
    TestStep.hello: 'Say hello',
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (progress.status) {
      TestStatus.ok => (Icons.check_circle, Colors.green),
      TestStatus.failed => (Icons.error, Theme.of(context).colorScheme.error),
      TestStatus.running => (Icons.more_horiz, Theme.of(context).disabledColor),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Text(_labels[progress.step]!),
        ],
      ),
    );
  }
}

/// "Agents from": each source a row with its icon, name and one line, in one card.
class BackendChoice extends StatelessWidget {
  const BackendChoice({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final MachineBackend selected;
  final ValueChanged<MachineBackend> onChanged;

  @override
  Widget build(BuildContext context) => Material(
    color: Tk.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Tk.radiusCard),
      side: BorderSide(color: Tk.line),
    ),
    child: Column(
      children: [
        for (final (i, b) in MachineBackend.values.indexed) ...[
          if (i > 0) Divider(height: 1, indent: Tk.s16, color: Tk.line),
          Semantics(
            selected: b == selected,
            inMutuallyExclusiveGroup: true,
            child: ListTile(
              key: Key('backend-${b.flag}'),
              leading: SizedBox(
                width: 32,
                child: Center(child: BackendIcon(b)),
              ),
              // A Wrap: at large text sizes the pill goes under the name.
              title: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(b.label),
                  if (b.experimental) const AiExperimentalPill(),
                ],
              ),
              subtitle: Text(b.blurb),
              trailing: AnimatedOpacity(
                opacity: b == selected ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: Icon(Icons.check, color: Tk.accent),
              ),
              onTap: () => onChanged(b),
            ),
          ),
        ],
      ],
    ),
  );
}
