import 'package:markdown_widget/markdown_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/tokens.dart';

/// Opens a tapped link in the browser. Only web and mail links: a message is
/// untrusted text, so no other scheme is ever launched.
Future<void> openLink(String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// The one markdown look for agent text: phone-sized, not document-sized.
MarkdownConfig chatMarkdownConfig({void Function(String url) onLink = _noop}) {
  TextStyle h(double size) => TextStyle(
    fontSize: size,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: Tk.text,
  );
  return MarkdownConfig.darkConfig.copy(
    configs: [
      const PConfig(textStyle: TextStyle(fontSize: 15, height: 1.45)),
      H1Config(style: h(20)),
      H2Config(style: h(18)),
      H3Config(style: h(16)),
      H4Config(style: h(15)),
      H5Config(style: h(15)),
      H6Config(style: h(15)),
      LinkConfig(
        style: const TextStyle(
          color: Tk.accent,
          decoration: TextDecoration.underline,
          decorationColor: Tk.accent,
        ),
        onTap: onLink,
      ),
      const CodeConfig(
        style: TextStyle(
          fontFamily: Tk.fontMono,
          fontSize: 13,
          backgroundColor: Tk.raised,
        ),
      ),
      PreConfig(
        padding: const EdgeInsets.all(Tk.s12),
        decoration: BoxDecoration(
          color: Tk.raised,
          borderRadius: BorderRadius.circular(Tk.radiusChip),
        ),
        textStyle: const TextStyle(fontFamily: Tk.fontMono, fontSize: 12.5),
      ),
    ],
  );
}

void _noop(String _) {}
