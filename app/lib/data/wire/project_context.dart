/// Read-only snapshot of a project gathered by `pocketd` (`project.context`).
class ProjectContext {
  const ProjectContext({
    required this.root,
    required this.tree,
    required this.docs,
    required this.snippets,
    required this.sources,
    this.gitBranch,
    this.gitStatus = '',
    this.gitCommits = const [],
  });

  final String root;
  final List<String> tree;
  final String? gitBranch;
  final String gitStatus;
  final List<String> gitCommits;
  final List<ProjectDoc> docs;
  final List<ProjectSnippet> snippets;
  final List<String> sources;

  factory ProjectContext.fromJson(Map<String, Object?> json) {
    final git = json['git'] as Map<String, Object?>?;
    return ProjectContext(
      root: (json['root'] as String?) ?? '',
      tree: [
        for (final t in (json['tree'] as List?) ?? const [])
          if (t is String) t,
      ],
      gitBranch: git?['branch'] as String?,
      gitStatus: (git?['status'] as String?) ?? '',
      gitCommits: [
        for (final c in (git?['commits'] as List?) ?? const [])
          if (c is String) c,
      ],
      docs: [
        for (final d in (json['docs'] as List?) ?? const [])
          if (d is Map<String, Object?>)
            ProjectDoc(
              path: (d['path'] as String?) ?? '',
              text: (d['text'] as String?) ?? '',
            ),
      ],
      snippets: [
        for (final s in (json['snippets'] as List?) ?? const [])
          if (s is Map<String, Object?>)
            ProjectSnippet(
              path: (s['path'] as String?) ?? '',
              line: (s['line'] as num?)?.toInt() ?? 1,
              text: (s['text'] as String?) ?? '',
            ),
      ],
      sources: [
        for (final s in (json['sources'] as List?) ?? const [])
          if (s is String) s,
      ],
    );
  }

  /// Compact plain-text representation suitable for an on-phone or API model prompt.
  String formatForPrompt() {
    final b = StringBuffer()..writeln('Project root: $root');
    if (gitBranch != null && gitBranch!.isNotEmpty) {
      b.writeln('Git branch: $gitBranch');
    }
    if (gitStatus.isNotEmpty) {
      b
        ..writeln('Git status:')
        ..writeln(gitStatus);
    }
    if (gitCommits.isNotEmpty) {
      b.writeln('Recent commits:');
      for (final c in gitCommits) {
        b.writeln('  $c');
      }
    }
    if (tree.isNotEmpty) {
      b.writeln('\nFiles:');
      for (final p in tree) {
        b.writeln('  $p');
      }
    }
    for (final d in docs) {
      b
        ..writeln('\n--- ${d.path} ---')
        ..writeln(d.text);
    }
    for (final s in snippets) {
      b
        ..writeln('\n--- ${s.path}:${s.line} ---')
        ..writeln(s.text);
    }
    return b.toString();
  }
}

class ProjectDoc {
  const ProjectDoc({required this.path, required this.text});
  final String path;
  final String text;
}

class ProjectSnippet {
  const ProjectSnippet({
    required this.path,
    required this.line,
    required this.text,
  });
  final String path;
  final int line;
  final String text;
}

/// An answer to a project question, together with the sources `pocketd` sent.
class ProjectAnswer {
  const ProjectAnswer({required this.text, this.sources = const []});
  final String text;
  final List<String> sources;
}
