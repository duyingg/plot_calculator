import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plot_calculator/domain.dart';
import 'package:plot_calculator/expression.dart';
import 'package:plot_calculator/manuscript.dart';
import 'package:plot_calculator/workbenches.dart';

Future<void> openComparison(WidgetTester tester, Json tool) async {
  tester.view.physicalSize = const Size(480, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ComparisonWorkbench(
          tool: tool,
          onCommit: (state) => tool['workbench'] = state,
        ),
      ),
    ),
  );
}

Future<void> enterComparison(
  WidgetTester tester,
  String label,
  String value,
) async {
  await tester.enterText(find.widgetWithText(TextField, label), value);
  await tester.pump();
}

Future<void> submitComparison(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, '计算'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('analysis opens a report and keeps the manuscript on return', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? clipboard;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ManuscriptWorkbench())),
    );
    final field = find.byType(TextField);
    final submit = find.widgetWithText(FilledButton, '提交分析');
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    final longSentence = '${'远' * 17}；${'灯' * 12}……${'岸' * 10}。';
    final text = '林舟走进码头。\n\n“等一下！”苏晚喊道。\n$longSentence';
    await tester.enterText(field, text);
    await tester.pump();
    await tester.tap(submit);
    final title = find.text('章节分析报告');
    for (var i = 0; i < 100 && title.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(title, findsOneWidget);
    expect(find.text('章节概览'), findsOneWidget);
    final examples = find.text('查看最长句摘录');
    await tester.ensureVisible(examples);
    await tester.pumpAndSettle();
    await tester.tap(examples);
    await tester.pumpAndSettle();
    expect(find.text('第 3 段 · 39 字'), findsOneWidget);
    expect(find.text(longSentence), findsOneWidget);
    await tester.tap(find.byTooltip('复制报告'));
    await tester.pumpAndSettle();
    expect(clipboard, contains('来源：手动输入'));
    expect(clipboard, contains('4. 字数与标点'));
    expect(clipboard, isNot(contains(longSentence)));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, text);
    expect(find.text('查看分析报告'), findsOneWidget);
    await tester.enterText(field, '$text 新增正文。');
    await tester.pump();
    expect(find.text('查看分析报告'), findsNothing);
  });

  testWidgets(
    'realm checks the predicted strength and preserves legacy inputs',
    (tester) async {
      final tool = newTool('realm')
        ..['workbench'] = {
          'major': ['100', '200'],
        };
      await openComparison(tester, tool);
      expect(find.byType(TextField), findsNWidgets(3));
      expect(
        find.widgetWithText(InputDecorator, 'A 境界一层实力（固定）'),
        findsOneWidget,
      );
      await enterComparison(tester, 'A 境界二层实力', '100');
      await enterComparison(tester, 'B 境界一层实力', '1000000');
      await enterComparison(tester, 'A 到 B 的境界层数', '3');
      await submitComparison(tester);
      expect(find.text('逻辑自洽'), findsOneWidget);
      expect(find.text('推算 B 境界一层实力 1000000'), findsOneWidget);
      expect(tool['workbench']['major'], ['100', '200']);
      expect(tool['workbench']['layerCount'], '3');

      await enterComparison(tester, 'B 境界一层实力', '1000');
      expect(find.text('逻辑自洽'), findsNothing);
      await submitComparison(tester);
      expect(find.text('逻辑不自洽'), findsOneWidget);
      await enterComparison(tester, 'A 到 B 的境界层数', '2.5');
      await submitComparison(tester);
      expect(find.textContaining('层数需为不小于 2 的整数'), findsOneWidget);
    },
  );

  testWidgets(
    'currency checks each household pair and includes tenfold boundary',
    (tester) async {
      final tool = newTool('currency');
      await openComparison(tester, tool);
      expect(find.byType(TextField), findsNWidgets(3));
      await enterComparison(tester, 'A 境界小康购买力', '1');
      await enterComparison(tester, 'A 境界富豪购买力', '10');
      await enterComparison(tester, 'B 境界购买力', '0.1');
      await submitComparison(tester);
      expect(find.text('购买力差距正常'), findsOneWidget);
      expect(find.text('A 与 B 境界基准 · 10 倍 · 正常'), findsOneWidget);

      await enterComparison(tester, 'A 境界小康购买力', '0.5');
      await enterComparison(tester, 'B 境界购买力', '10.1');
      await submitComparison(tester);
      expect(find.text('存在超出 10 倍的差距'), findsOneWidget);
      expect(find.text('A 小康与富豪 · 20 倍 · 超出 10 倍'), findsOneWidget);
      expect(find.text('A 与 B 境界基准 · 10.1 倍 · 超出 10 倍'), findsOneWidget);
      expect(tool['workbench']['bBase'], '10.1');

      await enterComparison(tester, 'B 境界购买力', '0');
      await submitComparison(tester);
      expect(find.text('B 境界购买力必须大于 0'), findsOneWidget);
    },
  );

  testWidgets(
    'sequence calculation stays visible with many inputs and updates after deletion',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tool = newTool('series')
        ..['workbench'] = {
          'formula': '∑(a)',
          'values': ['1', '2', '3', ...List.filled(247, '2')],
        };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NumericWorkbench(
              tool: tool,
              onCommit: (state) => tool['workbench'] = state,
            ),
          ),
        ),
      );
      final calculate = find.widgetWithText(FilledButton, '计算');
      final anchor = tester.getCenter(calculate);
      await tester.tap(calculate);
      await tester.pumpAndSettle();
      expect(find.text('500'), findsOneWidget);
      await tester.tap(find.byTooltip('删除第 2 项'));
      await tester.pumpAndSettle();
      expect(find.text('500'), findsNothing);
      final second = tester.widget<TextField>(
        find.widgetWithText(TextField, 'a₂'),
      );
      expect(second.controller!.text, '3');
      expect((tool['workbench']['values'] as List).length, 249);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.getCenter(calculate), anchor);
      await tester.tap(calculate);
      await tester.pumpAndSettle();
      expect(find.text('498'), findsOneWidget);
    },
  );

  test('calculator accepts summation, products and postfix factorial', () {
    double run(String notation) =>
        Expression(formulaSource(notation), {'a': 3, 'b': 4}).evaluate();
    expect(run('∑(a，b，2!)'), 9);
    expect(run('∏(a,b,2)'), 24);
    expect(run('2^3!'), 64);
    expect(run('−3! + 0！'), -5);
    expect(() => run('(-3)!'), throwsFormatException);
    expect(() => run('171!'), throwsFormatException);
  });

  test('sequence formulas expand to thousands of terms', () {
    final sequence = List<double>.generate(4000, (i) => i + 1.0);
    double run(String source) => Expression(
      formulaSource(source),
      const {},
      sequence: sequence,
    ).evaluate();
    expect(run('∑(a) ÷ n'), 2000.5);
    expect(run('均值(a)'), closeTo(2000.5, 0.000001));
    expect(run('最大值(a) − 最小值(a)'), 3999);
    expect(run('aₙ ÷ a₁ + a₁₀'), 4010);
    expect(() => run('a4001'), throwsFormatException);
  });

  test(
    'math notation round-trips roots, absolute values and chained exponents',
    () {
      final shown = formulaDisplay('sqrt(9)*abs(-2)+2^3^2');
      expect(shown, '√(9)×|−2|+2^3²');
      expect(Expression(formulaSource(shown), const {}).evaluate(), 518);
      expect(
        Expression(formulaSource('2^2.5'), const {}).evaluate(),
        closeTo(5.657, .001),
      );
    },
  );

  test('configured calculators may save more than 32 inputs', () {
    final t = newTool('calculator')
      ..addAll({'name': '大量参数', 'formula': 'a100 + a1'});
    t['inputs'] = [for (var i = 1; i <= 100; i++) inputDefinition('a$i')];
    validateTool(t);
    expect(
      calculate(t, {for (final item in objects(t, 'inputs')) item['id']: '1'}),
      2,
    );
  });

  test(
    'DOCX preserves paragraphs, soft breaks, punctuation and inline runs',
    () {
      final xml = utf8.encode(
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:body><w:p><w:r><w:t>青山</w:t><w:br/><w:t>“青山！”</w:t></w:r></w:p>'
        '<w:del><w:p><w:r><w:t>删去整段</w:t></w:r></w:p></w:del>'
        '<w:p/><w:tbl><w:tr><w:tc><w:p><w:r><w:t>青山。</w:t>'
        '<w:txbxContent><w:p><w:r><w:t>批注框</w:t></w:r></w:p></w:txbxContent>'
        '</w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>',
      );
      final archive = Archive()
        ..addFile(ArchiveFile('word/document.xml', xml.length, xml));
      final text = readManuscript('一章.docx', ZipEncoder().encodeBytes(archive));
      expect(text, '青山\u2028“青山！”\n\n青山。');
      final report = analyzeManuscript((text, '青山 100 n\n'));
      expect(report.paragraphs, 2);
      expect(report.characters, 6);
      expect(report.punctuation, 4);
      expect(report.dialogue, 1);
      expect(report.dialogueChars, 2);
      expect(report.short, 2);
      expect(report.top.single.key, '青山');
      expect(report.top.single.value, 3);
    },
  );

  test(
    'sentence pauses stay together and long samples retain paragraph order',
    () {
      final longest = '${'风' * 17}；${'海' * 105}……归来。';
      final report = analyzeManuscript((
        '编号 3.14。\n\n${'山' * 36}！\n$longest\n${'船' * 45}？\n${'灯' * 40}。',
        '',
      ));
      expect(report.paragraphs, 5);
      expect((report.short, report.medium, report.long), (1, 0, 4));
      expect(
        report.longest.map((example) => (example.paragraph, example.length)),
        [(3, 124), (4, 45), (5, 40)],
      );
      expect(report.longest.first.excerpt.runes.length, 97);
      expect(report.longest.first.excerpt, endsWith('…'));
    },
  );

  test('TXT supports UTF-8 and UTF-16 BOM and rejects unreadable files', () {
    expect(
      readManuscript('正文.txt', Uint8List.fromList(utf8.encode('文字。'))),
      '文字。',
    );
    expect(
      readManuscript('正文.txt', Uint8List.fromList([0xff, 0xfe, 0x87, 0x65])),
      '文',
    );
    expect(
      () => readManuscript('错.docx', Uint8List(10)),
      throwsFormatException,
    );
    expect(() => analyzeManuscript(('…！', '')), throwsFormatException);
  });
}
