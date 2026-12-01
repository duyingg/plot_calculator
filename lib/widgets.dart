import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const ink = Color(0xff193b37), green = Color(0xff167d6a);
const palette = [
  green,
  Color(0xff8873bb),
  Color(0xffc18b35),
  Color(0xffc96f5c),
];
const toolIcons = [
  Icons.calculate_outlined,
  Icons.menu_book_outlined,
  Icons.tune,
  Icons.person_outline,
  Icons.schedule,
  Icons.auto_awesome_outlined,
];
ThemeData appTheme(Brightness b, bool dense) {
  final scheme = ColorScheme.fromSeed(seedColor: green, brightness: b).copyWith(
    surface: b == Brightness.light ? Colors.white : const Color(0xff20332f),
    primaryContainer: b == Brightness.light
        ? const Color(0xffe1f1e9)
        : const Color(0xff284b42),
    outlineVariant: b == Brightness.light
        ? const Color(0xffdee7e2)
        : const Color(0xff425750),
    onSurface: b == Brightness.light ? ink : const Color(0xffe1eee8),
    onSurfaceVariant: b == Brightness.light
        ? const Color(0xff516a63)
        : const Color(0xffb5c8bf),
    primary: b == Brightness.light ? green : const Color(0xff85d7bb),
  );
  return ThemeData(
    fontFamily: 'NotoSansSC',
    fontFamilyFallback: const ['DejaVuSans'],
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: b == Brightness.light
        ? const Color(0xfff3f6f4)
        : const Color(0xff152522),
    visualDensity: dense ? VisualDensity.compact : VisualDensity.standard,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      centerTitle: false,
      scrolledUnderElevation: 0,
      systemOverlayStyle: b == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      contentPadding: const EdgeInsets.all(14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

class PageHeading extends StatelessWidget {
  final String title, subtitle;
  const PageHeading(this.title, this.subtitle, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class ToolGlyph extends StatelessWidget {
  final int icon;
  final Color color;
  final double size;
  const ToolGlyph({
    super.key,
    required this.icon,
    required this.color,
    this.size = 28,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(painter: _ToolGlyphPainter(icon, color)),
  );
}

class _ToolGlyphPainter extends CustomPainter {
  final int icon;
  final Color color;
  _ToolGlyphPainter(this.icon, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final p = Path();
    switch (icon) {
      case 0:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(5, 2, 14, 20),
            const Radius.circular(1),
          ),
          pen,
        );
        p.moveTo(8, 6);
        p.lineTo(16, 6);
        p.moveTo(8, 11);
        p.lineTo(10, 11);
        p.moveTo(14, 11);
        p.lineTo(16, 11);
        p.moveTo(8, 15);
        p.lineTo(10, 15);
        p.moveTo(14, 15);
        p.lineTo(16, 15);
        p.moveTo(8, 19);
        p.lineTo(10, 19);
        p.moveTo(14, 19);
        p.lineTo(16, 19);
      case 1:
        p.moveTo(12, 5);
        p.cubicTo(9, 2, 5, 2, 2, 4);
        p.lineTo(2, 21);
        p.cubicTo(5, 19, 9, 19, 12, 22);
        p.cubicTo(15, 19, 19, 19, 22, 21);
        p.lineTo(22, 4);
        p.cubicTo(19, 2, 15, 2, 12, 5);
        p.lineTo(12, 22);
      case 2:
        for (final y in [5.0, 12.0, 19.0]) {
          p.moveTo(2, y);
          p.lineTo(22, y);
        }
        p.moveTo(8, 2);
        p.lineTo(8, 8);
        p.moveTo(16, 9);
        p.lineTo(16, 15);
        p.moveTo(9, 16);
        p.lineTo(9, 22);
      case 3:
        canvas.drawCircle(const Offset(12, 7), 4, pen);
        p.moveTo(4, 22);
        p.lineTo(4, 20);
        p.cubicTo(4, 11, 20, 11, 20, 20);
        p.lineTo(20, 22);
        p.close();
      case 4:
        canvas.drawCircle(const Offset(12, 12), 10, pen);
        p.moveTo(12, 5);
        p.lineTo(12, 12);
        p.lineTo(17, 16);
      default:
        p.moveTo(12, 2);
        p.lineTo(15, 9);
        p.lineTo(22, 12);
        p.lineTo(15, 15);
        p.lineTo(12, 22);
        p.lineTo(9, 15);
        p.lineTo(2, 12);
        p.lineTo(9, 9);
        p.close();
    }
    canvas.drawPath(p, pen);
  }

  @override
  bool shouldRepaint(covariant _ToolGlyphPainter oldDelegate) =>
      oldDelegate.icon != icon || oldDelegate.color != color;
}

Widget section(String text) => Padding(
  padding: const EdgeInsets.only(top: 16, bottom: 8),
  child: Text(
    text,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
  ),
);
void message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
Future<bool> confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    ) ??
    false;
Future<String?> askText(
  BuildContext context,
  String title, [
  String initial = '',
]) async {
  final c = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: 100,
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.pop(ctx, v.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (c.text.trim().isNotEmpty) Navigator.pop(ctx, c.text.trim());
          },
          child: const Text('完成'),
        ),
      ],
    ),
  );
  // Controllers are retained until the closing route has finished animating.
  Future.delayed(const Duration(milliseconds: 400), c.dispose);
  return result;
}

class CalculationResult extends StatelessWidget {
  final String title, output;
  final bool compact;
  const CalculationResult({
    super.key,
    required this.title,
    required this.output,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(compact ? 12 : 24),
    decoration: BoxDecoration(
      color: ink,
      borderRadius: BorderRadius.circular(compact ? 12 : 22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: Colors.white70)),
        SizedBox(height: compact ? 4 : 16),
        SelectableText(
          output,
          semanticsLabel: '$title $output',
          style: TextStyle(
            color: Colors.white,
            fontSize: compact ? 22 : 32,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class EditorShell extends StatefulWidget {
  final String title;
  final Widget child;
  final VoidCallback onBack;
  final String? error;
  const EditorShell({
    super.key,
    required this.title,
    required this.child,
    required this.onBack,
    this.error,
  });

  @override
  State<EditorShell> createState() => _EditorShellState();
}

class _EditorShellState extends State<EditorShell> {
  DateTime? blockedBack;
  static const retryWindow = Duration(seconds: 2);

  void back() {
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final now = DateTime.now();
    final previous = blockedBack;
    widget.onBack();
    if (!mounted || route?.isCurrent != true) return;
    if (previous != null && now.difference(previous) <= retryWindow) {
      Navigator.pop(context);
    } else {
      blockedBack = now;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) return;
      back();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: back),
        title: Text(widget.title),
        actions: [
          if (widget.error != null)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消编辑'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: widget.child,
              ),
            ),
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '${widget.error}\n2 秒内再按返回可放弃未保存修改',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
