import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/wire/agent.dart';
import '../theme/tokens.dart';

/// The provider's mark, in one colour (assets/logos/README.md says where each comes from).
/// Always neutral: phase has its own signals, so the mark never changes colour.
class ProviderLogo extends StatelessWidget {
  const ProviderLogo(this.kind, {super.key, this.size = 18, this.color});

  final AgentKind kind;
  final double size;
  final Color? color;

  static String assetFor(AgentKind kind) =>
      'assets/logos/${switch (kind) {
        AgentKind.claude => 'claude',
        AgentKind.codex => 'openai',
        AgentKind.gemini => 'gemini',
        AgentKind.opencode => 'opencode',
        AgentKind.agy => 'agy',
        AgentKind.omp || AgentKind.pi || AgentKind.shell || AgentKind.other => 'terminal',
      }}.svg';

  @override
  Widget build(BuildContext context) => Semantics(
    label: kind.wire,
    child: ExcludeSemantics(
      child: SvgPicture.asset(
        assetFor(kind),
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color ?? Tk.textSoft, BlendMode.srcIn),
      ),
    ),
  );
}
