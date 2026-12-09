import 'dart:convert';
import 'dart:typed_data';

/// What pocketd knows about a folder under git: its branch, how far it is from
/// upstream, and its logo file. Every field may be missing.
class ProjectInfo {
  const ProjectInfo({
    this.branch,
    this.ahead,
    this.behind,
    this.logo,
    this.logoName,
  });

  factory ProjectInfo.fromJson(Map<String, Object?> j) {
    Uint8List? logo;
    if (j['logo'] case final String s when s.isNotEmpty) {
      try {
        logo = base64Decode(s);
      } on FormatException {
        logo = null;
      }
    }
    return ProjectInfo(
      branch: j['branch'] as String?,
      ahead: j['ahead'] as int?,
      behind: j['behind'] as int?,
      logo: logo,
      logoName: j['logo_name'] as String?,
    );
  }

  final String? branch;
  final int? ahead;
  final int? behind;
  final Uint8List? logo;

  /// The logo's path in the project; its extension says the format.
  final String? logoName;

  bool get logoIsSvg => logoName?.toLowerCase().endsWith('.svg') ?? false;

  /// `main ↑2 ↓3`: zero counts are left out; null without a branch.
  String? get branchLabel {
    final b = branch;
    if (b == null || b.isEmpty) return null;
    return [
      b,
      if ((ahead ?? 0) > 0) '↑$ahead',
      if ((behind ?? 0) > 0) '↓$behind',
    ].join(' ');
  }
}
