import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// `+a −r` for a diff.
({int added, int removed}) diffCounts(String diff) {
  var a = 0, r = 0;
  for (final line in diff.split('\n')) {
    if (line.startsWith('+') && !line.startsWith('+++')) {
      a++;
    } else if (line.startsWith('-') && !line.startsWith('---')) {
      r++;
    }
  }
  return (added: a, removed: r);
}

/// A diff in mono, added lines green and removed lines red. Long lines scroll sideways.
class DiffView extends StatelessWidget {
  const DiffView({super.key, required this.diff});

  final String diff;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in diff.split('\n'))
            Text(
              line.isEmpty ? ' ' : line,
              style: TextStyle(
                fontFamily: Tk.fontMono,
                fontSize: 12.5,
                color: line.startsWith('+')
                    ? Tk.ok
                    : (line.startsWith('-') ? Tk.danger : Tk.muted),
              ),
            ),
        ],
      ),
    );
  }
}
