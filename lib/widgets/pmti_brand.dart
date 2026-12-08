import 'package:material_ui/material_ui.dart';

class PmtiLogo extends StatelessWidget {
  const PmtiLogo({super.key, required this.height, this.compact = false});

  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(compact ? height / 5 : 10),
    child: Image.asset(
      compact ? 'assets/images/logo_mark.png' : 'assets/images/logo.png',
      height: height,
      width: compact ? height : null,
      fit: BoxFit.contain,
      excludeFromSemantics: compact,
      semanticLabel: 'PMTI Professional Mobile Training Institute',
    ),
  );
}

class PmtiTitle extends StatelessWidget {
  const PmtiTitle({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PmtiLogo(height: 26, compact: true),
      SizedBox(width: 8),
      Flexible(child: Text('PMTI Solutions', overflow: TextOverflow.ellipsis)),
    ],
  );
}

class PmtiSplash extends StatelessWidget {
  const PmtiSplash({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PmtiLogo(height: 120),
            SizedBox(height: 24),
            CircularProgressIndicator(semanticsLabel: 'Loading PMTI Solutions'),
          ],
        ),
      ),
    ),
  );
}
