import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// How to make WSL on Windows reachable from the phone, in the machine form. Quiet and
/// closed until asked for, or open when a Test could not reach the machine.
class WslHelp extends StatefulWidget {
  const WslHelp({super.key, this.initiallyOpen = false});

  final bool initiallyOpen;

  static const sshCommand = 'sudo systemctl enable --now ssh';
  static const firewallCommand =
      'New-NetFirewallHyperVRule -Name PocketDevDesk-SSH '
      '-DisplayName "PocketDevDesk WSL SSH" -Direction Inbound '
      "-VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' "
      '-Protocol TCP -LocalPorts 22 -Action Allow';
  static final guide = Uri.parse(
    'https://github.com/vtinev/pocketdevdesk#wsl-on-windows',
  );

  @override
  State<WslHelp> createState() => _WslHelpState();
}

class _WslHelpState extends State<WslHelp> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      key: const Key('wsl-help'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('wsl-help-toggle'),
            onPressed: () => setState(() => _open = !_open),
            icon: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18),
            label: const Text('Connecting to WSL on Windows?'),
          ),
        ),
        if (_open) ...[
          const Text(
            'WSL gets a new address each time it starts, so the phone cannot '
            'reach it directly. Set this up once:',
          ),
          const SizedBox(height: 8),
          const Text('1. In WSL, start SSH:'),
          _command(WslHelp.sshCommand, const Key('wsl-copy-ssh')),
          const Text(
            '2. On Windows, open WSL Settings, Networking, and set Networking '
            'mode to Mirrored. Then run wsl --shutdown and open WSL again.',
          ),
          const SizedBox(height: 8),
          const Text('3. In an administrator PowerShell, let SSH in:'),
          _command(WslHelp.firewallCommand, const Key('wsl-copy-firewall')),
          const Text(
            "4. Here, use the PC's address (ipconfig shows it) and port 22.",
          ),
          const SizedBox(height: 4),
          Text(
            'No Mirrored mode (Windows 10)? The guide has a script for that.',
            style: small,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('wsl-guide'),
              onPressed: () => launchUrl(
                WslHelp.guide,
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Open the guide'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _command(String text, Key key) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ),
      ),
      TextButton.icon(
        key: key,
        onPressed: () => Clipboard.setData(ClipboardData(text: text)),
        icon: const Icon(Icons.copy, size: 18),
        label: const Text('Copy'),
      ),
    ],
  );
}
