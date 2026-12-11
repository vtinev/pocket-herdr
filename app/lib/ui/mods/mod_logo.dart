import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';
import 'mod_icon.dart';

/// Logo names a mod may use, beside its icon names: the app's provider logos.
const modLogos = {
  'claude': 'claude',
  'openai': 'openai',
  'codex': 'openai',
  'gemini': 'gemini',
  'opencode': 'opencode',
  'agy': 'agy',
  'antigravity': 'agy',
  'copilot': 'copilot',
  'terminal': 'terminal',
};

/// The asset for a logo name; null for anything else.
String? modLogoAsset(String? name) =>
    modLogos[name] == null ? null : 'assets/logos/${modLogos[name]}.svg';

/// A mod's logo or icon by name, in one colour; null when the name is neither.
Widget? modLogo(String? name, {double size = 18, Color? color}) {
  final c = color ?? Tk.text;
  if (modLogoAsset(name) case final asset?) {
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
    );
  }
  if (modIcons[name] case final icon?) return Icon(icon, size: size, color: c);
  return null;
}
