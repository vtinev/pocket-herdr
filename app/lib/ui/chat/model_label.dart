/// A model id as a person says it: `claude-opus-5-5` is "Opus 5.5". Ids this does not
/// know are shown unchanged, so a new vendor never shows a wrong name.
String modelLabel(String id) {
  final bare = id.replaceAll(RegExp(r'\[.*\]$'), '');
  const families = 'opus|sonnet|haiku';
  String title(String f) => f[0].toUpperCase() + f.substring(1);
  String version(String major, String? minor) =>
      minor == null ? major : '$major.$minor';
  // claude-opus-5-5, claude-sonnet-4-5-20250929, claude-opus-4
  final modern = RegExp(
    '^claude-($families)-(\\d+)(?:-(\\d{1,2}))?(?:-\\d{8})?\$',
  ).firstMatch(bare);
  if (modern != null) {
    return '${title(modern[1]!)} ${version(modern[2]!, modern[3])}';
  }
  // claude-3-5-sonnet-20241022
  final older = RegExp(
    '^claude-(\\d+)(?:-(\\d{1,2}))?-($families)(?:-\\d{8})?\$',
  ).firstMatch(bare);
  if (older != null) {
    return '${title(older[3]!)} ${version(older[1]!, older[2])}';
  }
  return id;
}
