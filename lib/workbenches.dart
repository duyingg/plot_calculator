import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'domain.dart';
import 'expression.dart';
import 'manuscript.dart';
import 'widgets.dart' show CalculationResult, confirm, message;

List<TextEditingController> _controllers(
  Object? saved,
  List<String> defaults,
) => [
  for (final text in saved as List? ?? defaults)
    TextEditingController(text: text),
];

double _readNumber(TextEditingController controller, String label) {
  final number = double.tryParse(controller.text.trim());
  if (number == null || !number.isFinite) throw FormatException('请填写有效的$label');
  return number;
}

const _numericKeyboard = TextInputType.numberWithOptions(
  decimal: true,
  signed: true,
);

class ComparisonWorkbench extends StatefulWidget {
  final Json tool;
  final ValueChanged<Json> onCommit;
  const ComparisonWorkbench({
    super.key,
    required this.tool,
    required this.onCommit,
  });

  @override
  State<ComparisonWorkbench> createState() => _ComparisonWorkbenchState();
}

class _ComparisonWorkbenchState extends State<ComparisonWorkbench> {
  late final realm = widget.tool['type'] == 'realm';
  late final fields = realm
      ? const {
          'aSecond': 'A 境界二层实力',
          'bFirst': 'B 境界一层实力',
          'layerCount': 'A 到 B 的境界层数',
        }
      : const {
          'comfortable': 'A 境界小康购买力',
          'wealthy': 'A 境界富豪购买力',
          'bBase': 'B 境界购买力',
        };
  late final controllers = {
    for (final key in fields.keys)
      key: TextEditingController(
        text: (widget.tool['workbench'] as Json?)?[key],
      ),
  };
  String? verdict, error;
  List<String> details = const [];

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void changed() {
    setState(() {
      verdict = null;
      error = null;
    });
    widget.onCommit({
      ...?widget.tool['workbench'] as Json?,
      for (final entry in controllers.entries) entry.key: entry.value.text,
    });
  }

  double positiveInput(String key) {
    final label = fields[key]!;
    final value = _readNumber(controllers[key]!, label);
    if (value <= 0) throw FormatException('$label必须大于 0');
    return value;
  }

  void calculate() {
    FocusScope.of(context).unfocus();
    setState(() {
      try {
        if (realm) {
          calculateRealm();
        } else {
          calculateCurrency();
        }
        error = null;
      } on FormatException catch (e) {
        verdict = null;
        error = e.message.toString();
      }
    });
  }

  void calculateRealm() {
    final ratio = positiveInput('aSecond');
    final actual = positiveInput('bFirst');
    final count = int.tryParse(controllers['layerCount']!.text.trim());
    if (count == null || count < 2) {
      throw const FormatException('层数需为不小于 2 的整数，A 境界二层须在 B 境界一层之前');
    }
    final expected = math.pow(ratio, count).toDouble();
    final representable = expected.isFinite && expected > 0;
    final matches = representable && (actual / expected - 1).abs() <= 1e-9;
    verdict = matches ? '逻辑自洽' : '逻辑不自洽';
    details = [
      '每层倍率 ${parameterText(ratio)} 倍 · 跨 $count 层',
      '推算 B 境界一层实力 ${representable ? parameterText(expected) : '超出数值范围'}',
      '输入 B 境界一层实力 ${parameterText(actual)}',
    ];
  }

  void calculateCurrency() {
    final comfortable = positiveInput('comfortable');
    final wealthy = positiveInput('wealthy');
    final bBase = positiveInput('bBase');
    var allNormal = true;
    details = [];
    for (final (label, a, b) in [
      ('A 普通与小康', 1.0, comfortable),
      ('A 普通与富豪', 1.0, wealthy),
      ('A 小康与富豪', comfortable, wealthy),
      ('A 与 B 境界基准', 1.0, bBase),
    ]) {
      final ratio = math.max(a, b) / math.min(a, b);
      // Allow the one rounding step above 10 when dividing decimal inputs.
      final normal = ratio <= 10.000000000000002;
      allNormal = allNormal && normal;
      final displayed = ratio.isFinite ? '${parameterText(ratio)} 倍' : '超出数值范围';
      details.add('$label · $displayed · ${normal ? '正常' : '超出 10 倍'}');
    }
    verdict = allNormal ? '购买力差距正常' : '存在超出 10 倍的差距';
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      InputDecorator(
        decoration: InputDecoration(
          labelText: realm ? 'A 境界一层实力（固定）' : 'A 境界购买力（固定）',
        ),
        child: const Text('1'),
      ),
      for (final entry in fields.entries)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextField(
            controller: controllers[entry.key],
            keyboardType: entry.key == 'layerCount'
                ? TextInputType.number
                : _numericKeyboard,
            decoration: InputDecoration(labelText: entry.value),
            onChanged: (_) => changed(),
          ),
        ),
      const SizedBox(height: 12),
      Text(
        realm
            ? '按每层相同倍率推算。A 一层 → A 二层 → B 一层为 2 层。'
            : '差距按较大值除以较小值计算，10 倍以内为正常。',
      ),
      const SizedBox(height: 12),
      FilledButton(onPressed: calculate, child: const Text('计算')),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      if (verdict != null) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: CalculationResult(
            title: '计算结果',
            output: verdict!,
            compact: true,
          ),
        ),
        for (final detail in details)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(detail)),
      ],
    ],
  );
}

const defaultSeriesFormula = '∑(a)';

class SeriesFormulaField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  const SeriesFormulaField({
    super.key,
    required this.controller,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: PopupMenuButton<String>(
          tooltip: '选择公式模板',
          onSelected: (value) {
            controller.text = value;
            onChanged?.call(value);
          },
          itemBuilder: (_) => [
            for (final (name, formula) in const [
              ('求和', defaultSeriesFormula),
              ('连乘', '∏(a)'),
              ('平均值', '均值(a)'),
              ('最小项', '最小值(a)'),
              ('最大项', '最大值(a)'),
              ('末项除以首项', 'aₙ ÷ a₁'),
            ])
              PopupMenuItem(value: formula, child: Text('$name · $formula')),
          ],
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [Text('公式模板'), Icon(Icons.arrow_drop_down)],
            ),
          ),
        ),
      ),
      TextField(
        controller: controller,
        decoration: const InputDecoration(
          labelText: '数列公式',
          hintText: '∑(a) ÷ n',
        ),
        onChanged: onChanged,
      ),
    ],
  );
}

class NumericWorkbench extends StatefulWidget {
  final Json tool;
  final ValueChanged<Json> onCommit;
  const NumericWorkbench({
    super.key,
    required this.tool,
    required this.onCommit,
  });

  @override
  State<NumericWorkbench> createState() => _NumericWorkbenchState();
}

class _NumericWorkbenchState extends State<NumericWorkbench> {
  late final Json saved = widget.tool['workbench'] as Json? ?? {};
  late final values = _controllers(saved['values'], const ['', '']);
  late final formula = TextEditingController(
    text: saved['formula'] ?? defaultSeriesFormula,
  );
  String? result, error;

  @override
  void dispose() {
    for (final controller in [...values, formula]) {
      controller.dispose();
    }
    super.dispose();
  }

  void calculate() {
    FocusScope.of(context).unfocus();
    setState(() {
      result = null;
      error = null;
      try {
        final computed = Expression(
          formulaSource(formula.text),
          const {},
          sequence: [
            for (var i = 0; i < values.length; i++)
              _readNumber(values[i], indexedSymbol(i + 1)),
          ],
        ).evaluate();
        result = parameterText(computed);
      } on FormatException catch (e) {
        error = e.message.toString();
      }
    });
  }

  void changed() {
    setState(() {
      result = null;
      error = null;
    });
    final state = <String, dynamic>{
      'formula': formula.text,
      'values': values.map((field) => field.text).toList(),
    };
    if (jsonEncode(state) != jsonEncode(widget.tool['workbench'])) {
      widget.onCommit(state);
    }
  }

  Widget block(Widget child) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            key: const PageStorageKey('sequence'),
            slivers: [
              block(
                SeriesFormulaField(
                  controller: formula,
                  onChanged: (_) => changed(),
                ),
              ),
              block(
                Text(
                  '本次输入 · ${values.length} 项',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.builder(
                  itemCount: values.length,
                  findChildIndexCallback: (key) {
                    final index = values.indexOf(
                      (key as ObjectKey).value as TextEditingController,
                    );
                    return index < 0 ? null : index;
                  },
                  itemBuilder: (context, index) {
                    final controller = values[index];
                    return Padding(
                      key: ObjectKey(controller),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TextField(
                        controller: controller,
                        keyboardType: _numericKeyboard,
                        onChanged: (_) => changed(),
                        decoration: InputDecoration(
                          labelText: indexedSymbol(index + 1),
                          suffixIcon: values.length > 1
                              ? IconButton(
                                  tooltip: '删除第 ${index + 1} 项',
                                  onPressed: () {
                                    values.remove(controller);
                                    changed();
                                    WidgetsBinding.instance
                                        .addPostFrameCallback(
                                          (_) => controller.dispose(),
                                        );
                                  },
                                  icon: const Icon(Icons.close),
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ),
              block(
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      values.add(TextEditingController());
                      changed();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('添加计算项'),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
            ],
          ),
        ),
        Material(
          elevation: 3,
          color: theme.colorScheme.surface,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  Text(error!, style: TextStyle(color: theme.colorScheme.error))
                else if (result != null)
                  CalculationResult(
                    title: '计算结果',
                    output: result!,
                    compact: true,
                  ),
                FilledButton(onPressed: calculate, child: const Text('计算')),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<String>? _dictionary;
String _importManuscript((String, Uint8List) input) =>
    readManuscript(input.$1, input.$2);

Future<({String name, String text})?> pickTextDocument() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: ['txt', 'docx'],
  );
  if (file == null) return null;
  if ((await file.length() ?? 0) > manuscriptMaxFile) {
    throw const FormatException('文件超过 8 MB，请按章节拆分');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (bytes.length + chunk.length > manuscriptMaxFile) {
      throw const FormatException('文件超过 8 MB，请按章节拆分');
    }
    bytes.add(chunk);
  }
  final text = await compute(_importManuscript, (file.name, bytes.takeBytes()));
  return (name: file.name, text: text);
}

class ManuscriptWorkbench extends StatefulWidget {
  final Json? draft;
  final ValueChanged<Json?>? onDraftChanged;
  const ManuscriptWorkbench({super.key, this.draft, this.onDraftChanged});

  @override
  ManuscriptWorkbenchState createState() => ManuscriptWorkbenchState();
}

class ManuscriptWorkbenchState extends State<ManuscriptWorkbench>
    with WidgetsBindingObserver {
  late final input = TextEditingController(
    text: widget.draft?['text'] as String?,
  );
  late Json? saved = widget.draft;
  Timer? pendingDraft;
  ManuscriptReport? report;
  late String? filename = widget.draft?['filename'] as String?;
  late bool editedSource = widget.draft?['sourceChanged'] == true;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    pendingDraft?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    input.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      flushDraft();
    }
  }

  void flushDraft() {
    pendingDraft?.cancel();
    final onChanged = widget.onDraftChanged;
    if (onChanged == null) return;
    final value = input.text.isEmpty && filename == null
        ? null
        : <String, dynamic>{
            'text': input.text,
            if (filename case final name?) ...{
              'filename': name,
              'sourceChanged': editedSource,
            },
          };
    if (mapEquals(saved, value)) return;
    saved = value;
    onChanged(value);
  }

  void editDraft(String text) {
    setState(() {
      if (text.isEmpty) filename = null;
      editedSource = filename != null;
      report = null;
      error = null;
    });
    pendingDraft?.cancel();
    if (widget.onDraftChanged != null) {
      pendingDraft = Timer(const Duration(milliseconds: 500), flushDraft);
    }
  }

  Future<void> clearDraft() async {
    if (!await confirm(context, '清空当前草稿？', '正文和本次分析报告将从这个工具移除。') || !mounted) {
      return;
    }
    input.clear();
    editDraft('');
    flushDraft();
  }

  Future<void> importFile() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final document = await pickTextDocument();
      if (document == null ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final text = document.text;
      if (input.text.isNotEmpty && input.text != text) {
        final accepted = await confirm(
          context,
          '替换当前正文？',
          '导入新文件会替换当前正文和对应的分析报告。',
        );
        if (!accepted || !mounted) return;
      }
      setState(() {
        input.text = text;
        filename = document.name;
        editedSource = false;
        report = null;
      });
      flushDraft();
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted) setState(() => error = '文件读取失败，请检查文件后重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (busy || input.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    flushDraft();
    setState(() {
      busy = true;
      error = null;
      report = null;
    });
    try {
      final text = input.text;
      final String dictionary;
      try {
        dictionary = await (_dictionary ??= rootBundle.loadString(
          'assets/manuscript_dictionary.txt',
        ));
      } catch (_) {
        _dictionary = null;
        throw const FormatException('分词词典载入失败，请重试');
      }
      final analyzed = await compute(analyzeManuscript, (text, dictionary));
      if (mounted) {
        setState(() => report = analyzed);
        if (ModalRoute.of(context)?.isCurrent == true) openReport(analyzed);
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted) setState(() => error = '分析失败，请按章节拆分后重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get source =>
      filename == null ? '手动输入' : '$filename${editedSource ? '（导入后已修改）' : ''}';

  void openReport(ManuscriptReport value) {
    final origin = source;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ManuscriptReportPage(report: value, source: origin),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      OutlinedButton.icon(
        onPressed: busy ? null : importFile,
        icon: const Icon(Icons.upload_file),
        label: const Text('导入 TXT 或 DOCX'),
      ),
      if (filename != null)
        Text(source, maxLines: 2, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 12),
      TextField(
        controller: input,
        readOnly: busy,
        minLines: 6,
        maxLines: 12,
        inputFormatters: [
          TextInputFormatter.withFunction((oldValue, newValue) {
            if (newValue.text.length <= manuscriptMaxLength) return newValue;
            setState(() => error = '正文超过 30 万字符，本次输入未加入。');
            return oldValue;
          }),
        ],
        decoration: const InputDecoration(
          labelText: '小说正文',
          alignLabelWithHint: true,
        ),
        onChanged: editDraft,
      ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(
            '已输入 ${input.text.runes.length} 字符',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: busy || input.text.trim().isEmpty ? null : submit,
        child: const Text('提交分析'),
      ),
      if (input.text.isNotEmpty)
        TextButton(
          onPressed: busy ? null : clearDraft,
          child: const Text('清空草稿'),
        ),
      if (report case final value?)
        TextButton.icon(
          onPressed: () => openReport(value),
          icon: const Icon(Icons.summarize_outlined),
          label: const Text('查看分析报告'),
        ),
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );
}

class _ManuscriptReportPage extends StatefulWidget {
  final ManuscriptReport report;
  final String source;
  const _ManuscriptReportPage({required this.report, required this.source});

  @override
  State<_ManuscriptReportPage> createState() => _ManuscriptReportPageState();
}

class _ManuscriptReportPageState extends State<_ManuscriptReportPage> {
  bool exporting = false;
  late final sections = _reportSections(widget.report);
  late final text = [
    '章节分析报告',
    '来源：${widget.source}',
    for (final section in sections)
      '\n${section.title}\n${section.lines.join('\n')}',
  ].join('\n');

  Future<void> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) message(context, '已复制分析报告');
    } catch (_) {
      if (mounted) message(context, '无法访问剪贴板，可长按选择报告文字');
    }
  }

  Future<void> export() async {
    if (exporting) return;
    setState(() => exporting = true);
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: '导出章节分析报告',
        fileName: '章节分析报告-${DateTime.now().millisecondsSinceEpoch}.txt',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        bytes: Uint8List.fromList(utf8.encode('$text\n')),
      );
      if (mounted && path != null) message(context, '报告已导出');
    } catch (_) {
      if (mounted) message(context, '无法导出报告，请检查设备存储后重试');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = widget.report;
    final sentenceSegments = [
      (r.short, theme.colorScheme.primary),
      (r.medium, theme.colorScheme.secondary),
      (r.long, theme.colorScheme.tertiary),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('章节分析报告'),
        actions: [
          IconButton(
            tooltip: '复制报告',
            onPressed: copy,
            icon: const Icon(Icons.copy_outlined),
          ),
          IconButton(
            tooltip: '导出报告',
            onPressed: exporting ? null : export,
            icon: const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text('来源：${widget.source}', style: theme.textTheme.bodySmall),
            if (exporting) const LinearProgressIndicator(),
            for (final (index, section) in sections.indexed)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(section.title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      for (final (lineIndex, line) in section.lines.indexed)
                        Text(
                          line,
                          style: index == 0 && lineIndex == 0
                              ? theme.textTheme.headlineSmall
                              : null,
                        ),
                      if (section.title == '3. 对话与句长' && r.sentences > 0) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Row(
                            children: [
                              for (final (count, color) in sentenceSegments)
                                if (count > 0)
                                  Expanded(
                                    flex: count,
                                    child: ColoredBox(
                                      color: color,
                                      child: const SizedBox(height: 7),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 12,
                          children: [
                            for (final (i, label) in const [
                              '短句',
                              '中句',
                              '长句',
                            ].indexed)
                              Text(
                                '● $label',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: sentenceSegments[i].$2,
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (section.title == '3. 对话与句长' && r.longest.isNotEmpty)
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 4),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          title: const Text('查看最长句摘录'),
                          children: [
                            for (final sentence in r.longest)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '第 ${sentence.paragraph} 段 · ${sentence.length} 字',
                                      style: theme.textTheme.labelMedium,
                                    ),
                                    Text(sentence.excerpt),
                                  ],
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

List<({String title, List<String> lines})> _reportSections(ManuscriptReport r) {
  String percent(double ratio) => '${(ratio * 100).toStringAsFixed(1)}%';
  final paragraphHint = r.characters < 200
      ? '正文少于 200 字，分段判断仅供参考'
      : r.paragraphDensity < 15
      ? '段落偏少'
      : r.paragraphDensity > 45
      ? '分段偏密'
      : '分段处于参考区间';
  final repeated =
      r.top.isNotEmpty && r.top.first.value >= 3 && r.repeatRatio > .02;
  final dominant = [
    r.short,
    r.medium,
    r.long,
  ].any((n) => n * 5 >= r.sentences * 4);
  return [
    (
      title: '章节概览',
      lines: [
        '${r.characters} 字',
        '${r.paragraphs} 段 · ${r.sentences} 句 · ${r.punctuation} 个标点',
      ],
    ),
    (
      title: '1. 分段',
      lines: [
        '${r.paragraphs} 段 · ${r.paragraphDensity.toStringAsFixed(1)} 段/千字',
        '$paragraphHint。参考区间 15–45 段/千字。',
      ],
    ),
    (
      title: '2. 词汇重复',
      lines: [
        '统计 ${r.words} 个有效词，排除常用虚词和代词。',
        r.words < 80
            ? '词数少于 80，重复度判断仅供参考。'
            : repeated
            ? '最高频词占比 ${percent(r.repeatRatio)}，用词可能偏重复。'
            : '最高频词占比 ${percent(r.repeatRatio)}，未达到重复提醒条件。',
        '提示条件为最高频词出现至少 3 次，且占有效词数超过 2%。',
        for (final (i, item) in r.top.indexed)
          '${i + 1}. ${item.key}　${item.value} 次',
      ],
    ),
    (
      title: '3. 对话与句长',
      lines: [
        if (r.dialogue == 0)
          '未识别到引号或段首破折号标记的对话。'
        else ...[
          '识别到 ${r.dialogue} 处对话，共 ${r.dialogueChars} 字，占正文 ${percent(r.dialogueRatio)}。',
          r.dialogueRatio > .60 ? '对话占比偏高（超过 60%）。' : '对话占比处于参考范围（≤60%）。',
        ],
        '共 ${r.sentences} 句 · 短句 ${r.short} · 中句 ${r.medium} · 长句 ${r.long}',
        '短句 ≤15 字，中句 16–35 字，长句 ≥36 字。',
        '按句末标点和换段断句，分号和省略号按句内停顿处理。',
        r.sentences < 5
            ? '句子少于 5 句，句长分布仅供参考。'
            : dominant
            ? '一种句长占比达到 80%，句式可能缺少起伏。'
            : '句长分布有变化。',
      ],
    ),
    (
      title: '4. 字数与标点',
      lines: [
        '正文总字数 ${r.characters} 字',
        '标点符号 ${r.punctuation} 个 · 字与标点合计 ${r.characters + r.punctuation} 个',
        '正文按 Unicode 字母和数字逐字统计，标点单列，空白不计。',
      ],
    ),
  ];
}
