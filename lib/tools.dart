import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'domain.dart';
import 'expression.dart';
import 'store.dart';
import 'widgets.dart';
import 'workbenches.dart';

enum _RecordCollection {
  current('人体与动物世界纪录', 'world_records'),
  biology('旧版 · 人体与动物资料', 'world_records_biology_legacy'),
  statistics('旧版 · 世界之最与统计', 'world_records_statistics_legacy');

  const _RecordCollection(this.label, this.asset);
  final String label, asset;
}

enum _KnowledgeScope { all, personal, catalog }

class _IndexedEntry {
  final Json data;
  final bool builtIn;
  final String title, heading, searchable;

  _IndexedEntry(this.data, {this.builtIn = false})
    : title = (data['title'] as String).trim().toLowerCase(),
      heading = '${data['title']} ${data['tags']} ${data['category']}'
          .toLowerCase(),
      searchable =
          '${data['title']} ${data['tags']} ${data['category']} ${data['body']}'
              .toLowerCase();

  int matchRank(String phrase, List<String> words) {
    if (title == phrase) return 0;
    if (title.startsWith(phrase)) return 1;
    if (words.every(title.contains)) return 2;
    if (words.every(heading.contains)) return 3;
    return 4;
  }
}

List<_IndexedEntry> _indexCatalog(Uint8List bytes) => [
  for (final item in jsonDecode(utf8.decode(bytes)) as List)
    _IndexedEntry(item as Json, builtIn: true),
];

final _recordCache = <_RecordCollection, Future<List<_IndexedEntry>>>{};

Future<List<_IndexedEntry>> _loadWorldRecords(
  _RecordCollection collection,
) async {
  try {
    final data = await rootBundle.load('assets/${collection.asset}.json');
    return await compute(
      _indexCatalog,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } catch (_) {
    _recordCache.remove(collection);
    rethrow;
  }
}

class HomePage extends StatefulWidget {
  final AppStore store;
  final ValueChanged<bool> onLayoutChanged;
  final ValueChanged<String> onLocate;
  const HomePage({
    super.key,
    required this.store,
    required this.onLayoutChanged,
    required this.onLocate,
  });
  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  AppStore get s => widget.store;
  Json get p => s.current;
  Json? tool(String id) =>
      objects(p, 'tools').where((t) => t['id'] == id).firstOrNull;
  void open(Json t) =>
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ToolUse(store: s, toolId: t['id'], onLocate: widget.onLocate),
        ),
      ).then((_) {
        if (mounted) setState(() {});
      });
  Future<void> create({Json? folder}) async {
    final type = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              section('新建工具'),
              for (final (type, title, icon) in [
                ('calculator', '计算器', 0),
                ('series', '数列计算', 0),
              ])
                Card(
                  child: ListTile(
                    leading: Icon(toolIcons[icon]),
                    title: Text(title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(ctx, type),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (type == null || !mounted) return;
    final draft = newTool(type);
    if (type == 'series') {
      draft['name'] = typeName(type);
    }
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => ToolEditor(draft: draft, creating: true),
      ),
    );
    if (result != null) {
      objects(p, 'tools').add(result);
      ((folder?['items'] ?? p['small']) as List).add(result['id']);
      s.changed();
      setState(() {});
    }
  }

  Future<void> allTools({Json? folder}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ToolDirectory(
          store: s,
          folder: folder,
          onOpen: open,
          onEdit: editTool,
          onCreate: () => create(folder: folder),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> editTool(Json t) async {
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => ToolEditor(draft: clone<Json>(t))),
    );
    if (result != null) {
      final ts = objects(p, 'tools');
      ts[ts.indexOf(t)] = result;
      s.changed();
      setState(() {});
    }
  }

  bool editing = false;
  String? openFolder;

  void layout() {
    setState(() {
      editing = !editing;
      openFolder = null;
    });
    widget.onLayoutChanged(editing);
  }

  void drop(String id, List target, {String? before}) {
    if (!moveTool(p, id, target, before: before)) {
      if (id != before) message(context, '大图标区已满');
      return;
    }
    s.changed();
    setState(() {});
  }

  Widget dropTarget(Widget child, List target, {String? before}) {
    if (!editing) return child;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != before,
      onAcceptWithDetails: (details) =>
          drop(details.data, target, before: before),
      builder: (context, active, rejected) => DecoratedBox(
        decoration: BoxDecoration(
          color: active.isEmpty
              ? Colors.transparent
              : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: child,
      ),
    );
  }

  Widget dropArea(String label, List target) => dropTarget(
    Container(
      alignment: Alignment.center,
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Text(label, style: Theme.of(context).textTheme.bodySmall),
    ),
    target,
  );

  Widget iconDropSpace(String id, List target, {double? width}) =>
      dropTarget(SizedBox(key: ValueKey(id), width: width, height: 42), target);

  Future<void> deleteTool(Json t) async {
    if (!await confirm(context, '删除工具？', '将删除“${t['name']}”的配置和记录。') ||
        !mounted) {
      return;
    }
    removeTool(p, t['id']);
    s.changed();
    setState(() {});
  }

  Widget placed(String id, double side, List location) {
    final t = tool(id)!;
    final icon = tile(t, side);
    if (!editing) return icon;
    final canDelete = t['libraryRole'] == null;
    return dropTarget(
      Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Draggable<String>(
              key: ValueKey('drag-tool-$id'),
              data: id,
              feedback: Material(color: Colors.transparent, child: icon),
              childWhenDragging: Opacity(opacity: .3, child: icon),
              child: icon,
            ),
          ),
          if (canDelete)
            Positioned(
              right: 0,
              top: 0,
              child: IconButton(
                tooltip: '删除${t['name']}',
                alignment: Alignment.topRight,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(28),
                  minimumSize: const Size.square(28),
                  maximumSize: const Size.square(28),
                  padding: const EdgeInsets.only(top: 4, right: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => deleteTool(t),
                icon: const Icon(Icons.remove_circle, size: 16),
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
      location,
      before: id,
    );
  }

  Widget folderTile(Json folder, double side) =>
      dropTarget(tile(null, side, folder: folder), folder['items']);

  Widget tile(Json? t, double side, {Json? folder}) {
    final contents = folder == null
        ? <Json>[]
        : [
            for (final id in folder['items'])
              if (tool(id) != null) tool(id)!,
          ];
    return SizedBox(
      width: side + 12,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: editing
            ? folder == null
                  ? null
                  : () => setState(() {
                      openFolder = openFolder == folder['id']
                          ? null
                          : folder['id'];
                    })
            : t != null
            ? () => open(t)
            : folder != null
            ? () => allTools(folder: folder)
            : create,
        onLongPress: editing
            ? null
            : t != null
            ? () => editTool(t)
            : folder != null
            ? layout
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              key: ValueKey(
                folder != null
                    ? 'folder-shell-${folder['id']}'
                    : t != null
                    ? 'tool-icon-${t['id']}'
                    : 'add-tool-icon',
              ),
              width: side,
              height: side,
              padding: folder == null
                  ? EdgeInsets.zero
                  : EdgeInsets.all(side * .13),
              decoration: BoxDecoration(
                color: folder != null
                    ? Colors.transparent
                    : Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(side * .25),
                border: Border.all(
                  color: folder != null
                      ? green.withValues(alpha: .24)
                      : Theme.of(context).colorScheme.outlineVariant
                            .withValues(alpha: .55),
                ),
              ),
              child: folder != null
                  ? GridView.count(
                      key: ValueKey('folder-preview-${folder['id']}'),
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 2,
                      mainAxisSpacing: side * .07,
                      crossAxisSpacing: side * .07,
                      children: [
                        for (final item in contents.take(4))
                          Container(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Center(
                              child: ToolGlyph(
                                icon: item['icon'],
                                color: palette[item['color']],
                                size: side * .21,
                              ),
                            ),
                          ),
                        if (contents.isEmpty)
                          for (var i = 0; i < 4; i++)
                            Container(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: green.withValues(alpha: .08),
                                ),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                      ],
                    )
                  : Center(
                      child: t != null
                          ? ToolGlyph(
                              icon: t['icon'],
                              color: palette[t['color']],
                              size: side * .46,
                            )
                          : Icon(Icons.add, size: side * .45, color: green),
                    ),
            ),
            const SizedBox(height: 9),
            Text(
              t?['name'] ?? folder?['name'] ?? '添加',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: side > 60 ? 13 : 11,
                fontWeight: side > 60 ? FontWeight.w600 : FontWeight.w400,
                color: side > 60
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final width = c.maxWidth - 40;
      final big = (width * 84 / 432).clamp(50.0, 84.0), small = big / 1.5;
      final folders = objects(p, 'folders');
      final expandedFolder = folders
          .where((f) => f['id'] == openFolder)
          .firstOrNull;
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final id in (p['large'] as List).take(4))
                SizedBox(
                  width: width / 4,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: placed(id, big, p['large']),
                  ),
                ),
              if (editing && (p['large'] as List).length < 4)
                Expanded(child: iconDropSpace('large-drop', p['large'])),
            ],
          ),
          const SizedBox(height: 28),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (folders.isNotEmpty)
                SizedBox(
                  width: width / 4,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: folderTile(folders.first, big),
                  ),
                ),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 20,
                  children: [
                    for (final id in p['small']) placed(id, small, p['small']),
                    if (editing)
                      iconDropSpace('small-drop', p['small'], width: small)
                    else
                      tile(null, small),
                  ],
                ),
              ),
            ],
          ),
          if (folders.length > 1) ...[
            const SizedBox(height: 28),
            Wrap(
              spacing: 16,
              runSpacing: 20,
              children: [for (final f in folders.skip(1)) folderTile(f, big)],
            ),
          ],
          if (editing && expandedFolder != null) ...[
            const SizedBox(height: 16),
            section(expandedFolder['name']),
            Wrap(
              spacing: 8,
              runSpacing: 12,
              children: [
                for (final id in expandedFolder['items'])
                  placed(id, small, expandedFolder['items']),
                dropArea('移入文件夹', expandedFolder['items']),
              ],
            ),
          ],
          if (editing) ...[
            const SizedBox(height: 12),
            Wrap(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: const Text('新建文件夹'),
                  onPressed: () async {
                    final name = await askText(context, '新建文件夹');
                    if (name == null || !mounted) return;
                    final folder = {
                      'id': uid(),
                      'name': name,
                      'items': <String>[],
                    };
                    folders.add(folder);
                    s.changed();
                    setState(() => openFolder = folder['id'] as String);
                  },
                ),
              ],
            ),
          ],
        ],
      );
    },
  );
}

class _ToolDirectory extends StatefulWidget {
  final AppStore store;
  final Json? folder;
  final bool picking;
  final ValueChanged<Json> onOpen;
  final Future<void> Function(Json) onEdit;
  final Future<void> Function() onCreate;

  const _ToolDirectory({
    required this.store,
    required this.folder,
    required this.onOpen,
    required this.onEdit,
    required this.onCreate,
    this.picking = false,
  });

  @override
  State<_ToolDirectory> createState() => _ToolDirectoryState();
}

class _ToolDirectoryState extends State<_ToolDirectory> {
  final search = TextEditingController();
  AppStore get s => widget.store;
  Json get p => s.current;
  Json? get folder => widget.folder;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  List<({String name, List ids})> get locations => [
    (name: '首页大图标', ids: p['large'] as List),
    (name: '首页小图标', ids: p['small'] as List),
    for (final item in objects(p, 'folders'))
      (name: '文件夹 · ${item['name']}', ids: item['items'] as List),
  ];

  Future<void> move(Json tool) async {
    final id = tool['id'] as String;
    final target = await showDialog<List>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('移动「${tool['name']}」'),
        children: [
          for (final location in locations)
            if (!location.ids.contains(id))
              SimpleDialogOption(
                onPressed:
                    identical(location.ids, p['large']) &&
                        location.ids.length >= 4
                    ? null
                    : () => Navigator.pop(context, location.ids),
                child: Text(
                  identical(location.ids, p['large']) &&
                          location.ids.length >= 4
                      ? '${location.name}（已满）'
                      : location.name,
                ),
              ),
        ],
      ),
    );
    if (mounted && target != null && moveTool(p, id, target)) {
      s.changed();
      message(context, '已移动「${tool['name']}」');
    }
  }

  Future<void> addExisting() async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _ToolDirectory(
          store: s,
          folder: folder,
          picking: true,
          onOpen: widget.onOpen,
          onEdit: widget.onEdit,
          onCreate: widget.onCreate,
        ),
      ),
    );
    if (mounted && id != null && moveTool(p, id, folder!['items'])) s.changed();
  }

  Future<void> manageFolder(String action) async {
    final current = folder!;
    if (action == 'rename') {
      final name = await askText(context, '文件夹名称', current['name']);
      if (!mounted || name == null || name == current['name']) return;
      current['name'] = name;
      s.changed();
    } else {
      final ok = await confirm(context, '删除文件夹？', '文件夹内的工具将移到首页小图标区。');
      if (!mounted || !ok) return;
      (p['small'] as List).addAll(current['items'] as List);
      objects(p, 'folders').remove(current);
      s.changed();
      Navigator.pop(context);
    }
  }

  Future<void> manageTool(Json tool, String action) async {
    if (action == 'edit') {
      await widget.onEdit(tool);
    } else if (action == 'move') {
      await move(tool);
    } else if (tool['libraryRole'] == null &&
        await confirm(context, '永久删除工具？', '将删除「${tool['name']}」的配置、记录和资料。') &&
        mounted) {
      removeTool(p, tool['id']);
      s.changed();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final tools = {for (final tool in objects(p, 'tools')) tool['id']: tool};
      final place = {
        for (final location in locations)
          for (final id in location.ids) id: location.name,
      };
      final ids = folder?['items'] as List?;
      final candidates = widget.picking
          ? tools.values.where((tool) => !ids!.contains(tool['id']))
          : ids == null
          ? tools.values
          : [for (final id in ids) ?tools[id]];
      final terms = search.text.trim().toLowerCase().split(RegExp(r'\s+'));
      final matches = candidates.where((tool) {
        final text =
            '${tool['name']} ${tool['description']} ${typeName(tool['type'])} ${place[tool['id']] ?? ''}'
                .toLowerCase();
        return terms.every(text.contains);
      }).toList();
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.picking ? '移入已有工具' : folder?['name'] ?? '全部工具'),
          actions: [
            if (!widget.picking) ...[
              IconButton(
                tooltip: '新建工具',
                onPressed: widget.onCreate,
                icon: const Icon(Icons.add),
              ),
              if (folder != null) ...[
                IconButton(
                  tooltip: '移入已有工具',
                  onPressed: addExisting,
                  icon: const Icon(Icons.drive_file_move_outline),
                ),
                PopupMenuButton<String>(
                  tooltip: '管理文件夹',
                  onSelected: manageFolder,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'rename', child: Text('重命名文件夹')),
                    PopupMenuItem(value: 'delete', child: Text('删除文件夹')),
                  ],
                ),
              ],
            ],
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: '搜索工具',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () => setState(search.clear),
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        search.text.trim().isNotEmpty
                            ? '没有匹配的工具'
                            : widget.picking
                            ? '没有可以移入的工具'
                            : '这里还没有工具',
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final tool = matches[index];
                        final id = tool['id'];
                        return Card(
                          child: ListTile(
                            leading: ToolGlyph(
                              icon: tool['icon'],
                              color: palette[tool['color']],
                              size: 26,
                            ),
                            title: Text(
                              tool['name'],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${typeName(tool['type'])}${folder == null || widget.picking ? ' · ${place[id] ?? '未放置'}' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: widget.picking
                                ? () => Navigator.pop(context, id)
                                : () => widget.onOpen(tool),
                            trailing: widget.picking
                                ? null
                                : PopupMenuButton<String>(
                                    tooltip: '管理工具',
                                    onSelected: (action) =>
                                        manageTool(tool, action),
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(
                                        value: 'edit',
                                        child: Text('编辑配置'),
                                      ),
                                      const PopupMenuItem(
                                        value: 'move',
                                        child: Text('移动到…'),
                                      ),
                                      if (tool['libraryRole'] == null)
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Text('永久删除工具'),
                                        ),
                                    ],
                                  ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    },
  );
}

String typeName(String type) =>
    {
      'calculator': '自定义计算器',
      'adjustment': '参数调整工具',
      'knowledge': '知识库',
      'series': '数列计算',
      'manuscript': '字数计算器',
      'realm': '境界实力计算',
      'currency': '货币贬值计算',
    }[type] ??
    type;

class ToolEditor extends StatefulWidget {
  final Json draft;
  final bool creating;
  const ToolEditor({super.key, required this.draft, this.creating = false});
  @override
  State<ToolEditor> createState() => _ToolEditorState();
}

class _ToolEditorState extends State<ToolEditor> {
  late Json t = widget.draft;
  late final name = TextEditingController(text: t['name']),
      description = TextEditingController(text: t['description']),
      formula = TextEditingController(text: formulaDisplay(t['formula'])),
      resultName = TextEditingController(text: t['resultName']),
      unit = TextEditingController(text: t['unit']);
  late final seriesFormula = TextEditingController(
    text: (t['workbench'] as Json?)?['formula'] ?? defaultSeriesFormula,
  );
  bool get series => t['type'] == 'series';
  bool get showAppearance => t['type'] != 'calculator' && !series;
  String? error;
  @override
  void dispose() {
    for (final c in [
      name,
      description,
      formula,
      resultName,
      unit,
      seriesFormula,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void sync() {
    t.addAll({
      'name': name.text.trim(),
      if (showAppearance) 'description': description.text,
      'formula': formulaSource(formula.text),
      'resultName': resultName.text,
      'unit': unit.text,
    });
    if (series) {
      t['workbench'] = {
        ...?t['workbench'] as Json?,
        'formula': seriesFormula.text,
      };
    }
  }

  String preview() {
    if (formula.text.trim().isEmpty) return '填写公式后预览';
    try {
      final runtime = {
        for (final i in objects(t, 'inputs'))
          i['id'] as String: i['default']?.toString() ?? '',
      };
      final output = calculate({
        ...t,
        'formula': formulaSource(formula.text),
      }, runtime).toStringAsFixed(t['precision']);
      final suffix = unit.text.trim();
      return suffix.isEmpty ? output : '$output $suffix';
    } on FormatException catch (e) {
      return e.message.toString();
    } catch (_) {
      return '请检查配置';
    }
  }

  void addVariable() {
    final names = objects(t, 'inputs').map((item) => item['variable']).toSet();
    var index = 1;
    while (names.contains('a$index')) {
      index++;
    }
    final item = inputDefinition('a$index');
    if (t['type'] == 'adjustment') item.addAll({'min': 0.0, 'max': 100.0});
    setState(() => objects(t, 'inputs').add(item));
  }

  Future<void> input(Json original) async {
    final item = clone<Json>(original);
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            InputEditor(draft: item, adjustment: t['type'] == 'adjustment'),
      ),
    );
    if (mounted && result != null) {
      setState(() {
        if (original['variable'] != result['variable']) {
          formula.text = formula.text.replaceAll(
            RegExp('\\b${RegExp.escape(original['variable'])}\\b'),
            result['variable'],
          );
        }
        objects(t, 'inputs')[objects(t, 'inputs').indexOf(original)] = result;
      });
    }
  }

  void save() {
    sync();
    try {
      validateTool(t);
      t['updated'] = now();
      final ids = objects(t, 'inputs').map((i) => i['id']).toSet();
      (t['runtime'] as Json).removeWhere((k, v) => !ids.contains(k));
      Navigator.pop(context, t);
    } on FormatException catch (e) {
      setState(() => error = e.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) => EditorShell(
    title: '${widget.creating ? '创建' : '编辑'}${typeName(t['type'])}',
    error: error,
    onBack: () {
      if (widget.creating &&
          !series &&
          name.text.trim().isEmpty &&
          formula.text.trim().isEmpty &&
          objects(t, 'inputs').isEmpty) {
        Navigator.pop(context);
      } else {
        save();
      }
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: name,
          readOnly: t['libraryRole'] != null,
          decoration: const InputDecoration(labelText: '工具名称 *'),
        ),
        if (showAppearance) ...[
          const SizedBox(height: 12),
          TextField(
            controller: description,
            decoration: const InputDecoration(labelText: '说明'),
            maxLines: 2,
          ),
          section('图标与颜色'),
          Wrap(
            spacing: 8,
            children: [
              for (var i = 0; i < toolIcons.length; i++)
                ChoiceChip(
                  label: Icon(toolIcons[i]),
                  selected: t['icon'] == i,
                  onSelected: (_) => setState(() => t['icon'] = i),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              for (var i = 0; i < palette.length; i++)
                ChoiceChip(
                  label: Icon(Icons.circle, color: palette[i]),
                  selected: t['color'] == i,
                  onSelected: (_) => setState(() => t['color'] = i),
                ),
            ],
          ),
        ],
        if (series) SeriesFormulaField(controller: seriesFormula),
        if (isFormulaTool(t)) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              section('输入项'),
              TextButton.icon(
                onPressed: addVariable,
                icon: const Icon(Icons.add),
                label: const Text('添加变量'),
              ),
            ],
          ),
          ...objects(t, 'inputs').asMap().entries.map(
            (e) => Card(
              child: ListTile(
                leading: CircleAvatar(child: Text(e.value['variable'])),
                title: Text(e.value['label']),
                subtitle: Text(
                  '默认 ${e.value['default'] ?? '未填写'} ${e.value['unit']}',
                ),
                onTap: () => input(e.value),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '上移',
                      onPressed: e.key > 0
                          ? () => setState(() {
                              final items = objects(t, 'inputs');
                              items.insert(e.key - 1, items.removeAt(e.key));
                            })
                          : null,
                      icon: const Icon(Icons.arrow_upward, size: 18),
                    ),
                    IconButton(
                      tooltip: '删除变量',
                      onPressed: () async {
                        if (await confirm(
                          context,
                          '删除输入项？',
                          '若公式引用 ${e.value['variable']}，请修复公式后保存。',
                        )) {
                          setState(() => objects(t, 'inputs').remove(e.value));
                        }
                      },
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ),
          section('计算公式'),
          TextField(
            controller: formula,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '标准表达式',
              hintText: '√(a²+b²+c²)',
            ),
            maxLines: 3,
          ),
          Wrap(
            spacing: 6,
            children:
                [
                      ...objects(
                        t,
                        'inputs',
                      ).map((i) => i['variable'] as String),
                      '√(',
                      '|',
                      '最小值(',
                      '最大值(',
                      '∑(',
                      '∏(',
                      '!',
                      '×',
                      '÷',
                    ]
                    .map(
                      (text) => ActionChip(
                        label: Text(text),
                        onPressed: () {
                          final selection = formula.selection;
                          final at = selection.isValid
                              ? selection.start
                              : formula.text.length;
                          formula.text = formula.text.replaceRange(
                            at,
                            selection.isValid ? selection.end : at,
                            text,
                          );
                          formula.selection = TextSelection.collapsed(
                            offset: at + text.length,
                          );
                          setState(() {});
                        },
                      ),
                    )
                    .toList(),
          ),
          section('结果设置'),
          TextField(
            controller: resultName,
            decoration: const InputDecoration(labelText: '结果名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: unit,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '结果单位'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: t['precision'],
            decoration: const InputDecoration(labelText: '显示小数位数'),
            items: List.generate(
              11,
              (i) => DropdownMenuItem(value: i, child: Text('$i 位')),
            ),
            onChanged: (v) => setState(() => t['precision'] = v!),
          ),
          const SizedBox(height: 12),
          InputDecorator(
            decoration: const InputDecoration(labelText: '即时预览 · 默认值'),
            child: Text(preview()),
          ),
        ],
      ],
    ),
  );
}

class InputEditor extends StatefulWidget {
  final Json draft;
  final bool adjustment;
  const InputEditor({super.key, required this.draft, required this.adjustment});
  @override
  State<InputEditor> createState() => _InputEditorState();
}

class _InputEditorState extends State<InputEditor> {
  late Json d = widget.draft;
  late final fields = {
    for (final k in [
      'variable',
      'label',
      'default',
      'unit',
      'min',
      'max',
      'step',
    ])
      k: TextEditingController(text: d[k]?.toString() ?? ''),
  };
  String? error;
  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    try {
      for (final k in ['variable', 'label', 'unit']) {
        d[k] = fields[k]!.text.trim();
      }
      if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(d['variable']) ||
          d['label'] == '') {
        throw const FormatException('请填写合法变量名和名称');
      }
      for (final k in ['default', 'min', 'max', 'step']) {
        final raw = fields[k]!.text.trim();
        d[k] = raw.isEmpty ? null : double.tryParse(raw);
        if (raw.isNotEmpty && (d[k] == null || !(d[k] as double).isFinite)) {
          throw const FormatException('请填写有效数值');
        }
      }
      if (d['min'] != null && d['max'] != null && d['min'] > d['max']) {
        throw const FormatException('最小值大于最大值');
      }
      if (widget.adjustment &&
          (d['min'] == null ||
              d['max'] == null ||
              d['min'] >= d['max'] ||
              d['step'] == null ||
              d['step'] <= 0)) {
        throw const FormatException('请填写有效范围及正步长');
      }
      if (d['default'] != null) {
        final v = d['default'] as double;
        if (d['min'] != null && v < d['min'] ||
            d['max'] != null && v > d['max']) {
          throw const FormatException('默认值超出范围');
        }
        if (d['integer'] && v != v.roundToDouble()) {
          throw const FormatException('默认值需为整数');
        }
        if (widget.adjustment &&
            (((v - d['min']) / d['step']) -
                        ((v - d['min']) / d['step']).round())
                    .abs() >
                1e-6) {
          throw const FormatException('默认值不符合步长');
        }
      }
      Navigator.pop(context, d);
    } on FormatException catch (e) {
      setState(() => error = e.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) => EditorShell(
    title: '配置输入项',
    error: error,
    onBack: save,
    child: Column(
      children: [
        for (final e in {
          'variable': '公式变量名 *（字母开头）',
          'label': '显示名称 *',
          'default': '默认值（可空）',
          'unit': '单位',
          'min': '最小值',
          'max': '最大值',
          if (widget.adjustment) 'step': '步长',
        }.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: TextField(
              controller: fields[e.key],
              decoration: InputDecoration(labelText: e.value),
              keyboardType: ['default', 'min', 'max', 'step'].contains(e.key)
                  ? const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    )
                  : TextInputType.text,
            ),
          ),
        SwitchListTile(
          title: const Text('仅限整数'),
          value: d['integer'],
          onChanged: (v) => setState(() => d['integer'] = v),
        ),
        SwitchListTile(
          title: const Text('必填'),
          value: d['required'],
          onChanged: (v) => setState(() => d['required'] = v),
        ),
      ],
    ),
  );
}

class ToolUse extends StatefulWidget {
  final AppStore store;
  final String toolId;
  final ValueChanged<String>? onLocate;
  const ToolUse({
    super.key,
    required this.store,
    required this.toolId,
    this.onLocate,
  });
  @override
  State<ToolUse> createState() => _ToolUseState();
}

class _ToolUseState extends State<ToolUse> with WidgetsBindingObserver {
  final manuscriptKey = GlobalKey<ManuscriptWorkbenchState>();
  Timer? _inputSave;
  Json get p => widget.store.current;
  Json get t => objects(p, 'tools').firstWhere((t) => t['id'] == widget.toolId);
  final fields = <String, TextEditingController>{};
  String query = '', category = '';
  _KnowledgeScope knowledgeScope = _KnowledgeScope.all;
  final knowledgeSearch = TextEditingController();
  final knowledgeScroll = ScrollController();
  bool importingEntry = false;
  List<_IndexedEntry>? personalIndex;
  _RecordCollection collection = _RecordCollection.current;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    resetFields();
  }

  void resetFields() {
    for (final c in fields.values) {
      c.dispose();
    }
    fields.clear();
    for (final i in objects(t, 'inputs')) {
      fields[i['id']] = TextEditingController(
        text: t['runtime'][i['id']] ?? i['default']?.toString() ?? '',
      );
    }
  }

  @override
  void dispose() {
    _inputSave?.cancel();
    knowledgeSearch.dispose();
    knowledgeScroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Json runtime() => {for (final e in fields.entries) e.key: e.value.text};
  String result() {
    try {
      return calculate(t, runtime()).toStringAsFixed(t['precision']);
    } on FormatException catch (e) {
      return e.message.toString();
    }
  }

  void inputChanged() {
    setState(() {});
    _inputSave?.cancel();
    _inputSave = Timer(const Duration(milliseconds: 300), commitInput);
  }

  void commitInput() {
    _inputSave?.cancel();
    final values = runtime();
    final stored = t['runtime'] as Json;
    if (values.length == stored.length &&
        values.entries.every((e) => stored[e.key] == e.value)) {
      return;
    }
    t['runtime'] = values;
    widget.store.changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        isFormulaTool(t)) {
      commitInput();
    }
  }

  void saveRuntime() {
    _inputSave?.cancel();
    final values = runtime(), stored = t['runtime'] as Json;
    var changed =
        values.length != stored.length ||
        values.entries.any((e) => stored[e.key] != e.value);
    if (changed) t['runtime'] = values;
    try {
      final value = calculate(t, runtime()).toStringAsFixed(t['precision']);
      final history = objects(t, 'history');
      final inputText = objects(
        t,
        'inputs',
      ).map((i) => '${i['variable']}=${fields[i['id']]!.text}').join(' · ');
      final last = history.lastOrNull;
      if (last == null ||
          last['result'] != value ||
          last['formula'] != t['formula'] ||
          last['inputText'] != inputText) {
        history.add({
          'time': now(),
          'result': value,
          'formula': t['formula'],
          'inputText': inputText,
        });
        changed = true;
      }
      if (history.length > 20) history.removeAt(0);
    } catch (_) {}
    if (changed) {
      widget.store.changed();
      if (mounted) setState(() {});
    }
  }

  Future<void> edit() async {
    if (isFormulaTool(t)) saveRuntime();
    manuscriptKey.currentState?.flushDraft();
    final draft = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => ToolEditor(draft: clone<Json>(t))),
    );
    if (draft != null) {
      final ts = objects(p, 'tools');
      ts[ts.indexWhere((i) => i['id'] == widget.toolId)] = draft;
      widget.store.changed();
      personalIndex = null;
      setState(resetFields);
    }
  }

  void closeTool() {
    manuscriptKey.currentState?.flushDraft();
    if (isFormulaTool(t)) saveRuntime();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final output = isFormulaTool(t) ? result() : '';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) closeTool();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: closeTool),
          title: Text(t['name']),
          actions: [
            IconButton(
              tooltip: '编辑工具配置',
              onPressed: edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
        body: t['type'] == 'knowledge'
            ? knowledge()
            : t['type'] == 'realm' || t['type'] == 'currency'
            ? ComparisonWorkbench(
                key: ObjectKey(t),
                tool: t,
                onCommit: (state) {
                  t['workbench'] = state;
                  widget.store.changed();
                },
              )
            : t['type'] == 'manuscript'
            ? ManuscriptWorkbench(
                key: manuscriptKey,
                draft: t['manuscriptDraft'] as Json?,
                onDraftChanged: (draft) {
                  if (draft == null) {
                    t.remove('manuscriptDraft');
                  } else {
                    t['manuscriptDraft'] = draft;
                  }
                  widget.store.changed();
                },
              )
            : t['type'] == 'series'
            ? NumericWorkbench(
                key: ObjectKey(t),
                tool: t,
                onCommit: (state) {
                  t['workbench'] = state;
                  widget.store.changed();
                },
              )
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Text(
                      formulaDisplay(t['formula']),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      section('本次输入'),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            for (final i in objects(t, 'inputs')) {
                              fields[i['id']]!.text =
                                  i['default']?.toString() ?? '';
                            }
                          });
                          inputChanged();
                        },
                        child: const Text('重置'),
                      ),
                    ],
                  ),
                  for (final i in objects(t, 'inputs'))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          TextField(
                            controller: fields[i['id']],
                            onChanged: (_) => inputChanged(),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            decoration: InputDecoration(
                              labelText: i['label'] == i['variable']
                                  ? '${i['label']}'
                                  : '${i['label']} (${i['variable']})',
                              suffixText: i['unit'],
                            ),
                          ),
                          if (t['type'] == 'adjustment')
                            Slider(
                              value:
                                  (double.tryParse(fields[i['id']]!.text) ??
                                          (i['default'] as num?)?.toDouble() ??
                                          (i['min'] as num).toDouble())
                                      .clamp(
                                        (i['min'] as num).toDouble(),
                                        (i['max'] as num).toDouble(),
                                      ),
                              min: (i['min'] as num).toDouble(),
                              max: (i['max'] as num).toDouble(),
                              onChanged: (v) {
                                setState(() {
                                  final ticks = ((v - i['min']) / i['step'])
                                      .round();
                                  fields[i['id']]!.text = parameterText(
                                    ((i['min'] as num) +
                                            ticks * (i['step'] as num))
                                        .clamp(i['min'], i['max']),
                                  );
                                });
                                inputChanged();
                              },
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: CalculationResult(
                      title: t['resultName'],
                      output: '$output ${t['unit']}'.trimRight(),
                    ),
                  ),

                  if (objects(t, 'history').isNotEmpty) ...[
                    section('最近计算'),
                    ...objects(t, 'history').reversed.map(
                      (h) => ListTile(
                        title: Text(h['result']),
                        subtitle: Text('${h['inputText'] ?? ''}\n${h['time']}'),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget knowledge() {
    if (t['worldRecords'] != true) return knowledgeList();
    return FutureBuilder<List<_IndexedEntry>>(
      future: _recordCache.putIfAbsent(
        collection,
        () => _loadWorldRecords(collection),
      ),
      builder: (context, snapshot) => knowledgeList(
        builtIn: snapshot.connectionState == ConnectionState.done
            ? snapshot.data ?? const []
            : const [],
        status: snapshot.connectionState != ConnectionState.done
            ? const LinearProgressIndicator()
            : snapshot.hasError
            ? TextButton(
                onPressed: () => setState(() {}),
                child: const Text('内置资料载入失败，点击重试'),
              )
            : null,
      ),
    );
  }

  void changeKnowledgeFilter(VoidCallback change) {
    if (knowledgeScroll.hasClients && knowledgeScroll.offset > 0) {
      knowledgeScroll.jumpTo(0);
    }
    setState(change);
  }

  Widget knowledgeList({
    List<_IndexedEntry> builtIn = const [],
    Widget? status,
  }) {
    final hasCatalog = t['worldRecords'] == true;
    final entries = [
      if (knowledgeScope != _KnowledgeScope.catalog)
        ...(personalIndex ??= objects(
          t,
          'entries',
        ).reversed.map(_IndexedEntry.new).toList()),
      if (knowledgeScope != _KnowledgeScope.personal) ...builtIn,
    ];
    final categories = {
      for (final e in entries) e.data['category'] as String,
    }.where((value) => value.isNotEmpty).toList()..sort();
    final effectiveCategory = categories.contains(category) ? category : '';
    final words = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    final phrase = words.join(' ');
    final ranked = List.generate(5, (_) => <_IndexedEntry>[]);
    for (final entry in entries) {
      if (effectiveCategory.isNotEmpty &&
          entry.data['category'] != effectiveCategory) {
        continue;
      }
      if (words.every(entry.searchable.contains)) {
        ranked[words.isEmpty ? 0 : entry.matchRank(phrase, words)].add(entry);
      }
    }
    final matches = ranked.expand((bucket) => bucket).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: TextField(
            controller: knowledgeSearch,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: '搜索标题、正文或标签',
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      icon: const Icon(Icons.close),
                      onPressed: () => changeKnowledgeFilter(() {
                        knowledgeSearch.clear();
                        query = '';
                      }),
                    ),
            ),
            onChanged: (value) => changeKnowledgeFilter(() => query = value),
          ),
        ),
        Expanded(
          child: CustomScrollView(
            controller: knowledgeScroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                sliver: SliverList.list(
                  children: [
                    if (hasCatalog) ...[
                      SegmentedButton<_KnowledgeScope>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: _KnowledgeScope.all,
                            label: Text('全部'),
                          ),
                          ButtonSegment(
                            value: _KnowledgeScope.personal,
                            label: Text('我的资料'),
                          ),
                          ButtonSegment(
                            value: _KnowledgeScope.catalog,
                            label: Text('内置资料'),
                          ),
                        ],
                        selected: {knowledgeScope},
                        onSelectionChanged: (value) =>
                            changeKnowledgeFilter(() {
                              knowledgeScope = value.single;
                              category = '';
                            }),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (hasCatalog &&
                        knowledgeScope != _KnowledgeScope.personal)
                      DropdownButton<_RecordCollection>(
                        value: collection,
                        isExpanded: true,
                        items: [
                          for (final item in _RecordCollection.values)
                            DropdownMenuItem(
                              value: item,
                              child: Text(item.label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null || value == collection) return;
                          changeKnowledgeFilter(() {
                            collection = value;
                            category = '';
                          });
                        },
                      ),
                    if (knowledgeScope != _KnowledgeScope.personal) ?status,
                    if (categories.isNotEmpty)
                      DropdownButton<String>(
                        isExpanded: true,
                        value: effectiveCategory,
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('全部分类'),
                          ),
                          for (final value in categories)
                            DropdownMenuItem(
                              value: value,
                              child: Text(
                                value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) =>
                            changeKnowledgeFilter(() => category = value ?? ''),
                      ),
                    if (builtIn.isNotEmpty)
                      if (knowledgeScope != _KnowledgeScope.personal)
                        Text('共 ${matches.length} 条 · 内置 ${builtIn.length} 条')
                      else
                        Text('共 ${matches.length} 条')
                    else
                      Text('共 ${matches.length} 条'),
                    TextButton.icon(
                      onPressed: importingEntry ? null : importEntry,
                      icon: const Icon(Icons.file_upload_outlined),
                      label: const Text('导入资料'),
                    ),
                    if (matches.isEmpty &&
                        (status == null ||
                            knowledgeScope == _KnowledgeScope.personal))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Column(
                          children: [
                            Text(
                              words.isNotEmpty || effectiveCategory.isNotEmpty
                                  ? '没有符合当前筛选的资料'
                                  : '此处还没有资料',
                            ),
                            if (words.isNotEmpty ||
                                effectiveCategory.isNotEmpty)
                              TextButton(
                                onPressed: () => changeKnowledgeFilter(() {
                                  knowledgeSearch.clear();
                                  query = '';
                                  category = '';
                                }),
                                child: const Text('清除筛选'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final match = matches[index];
                    final e = match.data;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          match.builtIn ? Icons.public : Icons.bookmark_outline,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: Text(e['title']),
                        subtitle: Text(
                          '${match.builtIn ? '内置资料' : '个人资料'} · ${e['category']}\n${e['body']}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          if (match.builtIn) {
                            showWorldRecord(e);
                          } else {
                            entry(e);
                          }
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void showWorldRecord(Json record) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('内置资料')),
          body: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                record['title'],
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              SelectableText("${record['body']}\n\n来源\n${record['source']}"),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  entry(null, {
                    'id': uid(),
                    'title': record['title'],
                    'category': record['category'],
                    'tags': record['tags'],
                    'body': "${record['body']}\n\n来源\n${record['source']}",
                    'links': <String>[],
                    'updated': now(),
                  });
                },
                child: const Text('复制为可编辑资料'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> importEntry() async {
    setState(() => importingEntry = true);
    try {
      final file = await pickTextDocument();
      if (!mounted ||
          file == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (file.text.trim().isEmpty) throw const FormatException('文件没有正文');
      await entry(null, {
        'id': uid(),
        'title': file.name.replaceFirst(
          RegExp(r'\.(txt|docx)$', caseSensitive: false),
          '',
        ),
        'category': '未分类',
        'tags': '',
        'body': file.text,
        'links': <String>[],
        'updated': now(),
      });
    } on FormatException catch (e) {
      if (mounted) message(context, e.message.toString());
    } catch (_) {
      if (mounted) message(context, '无法导入资料');
    } finally {
      if (mounted) setState(() => importingEntry = false);
    }
  }

  Future<void> entry([Json? e, Json? initial]) async {
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => EntryEditor(
          draft: clone<Json>(
            e ??
                initial ??
                {
                  'id': uid(),
                  'title': '',
                  'category': '未分类',
                  'tags': '',
                  'body': '',
                  'links': <String>[],
                  'updated': now(),
                },
          ),
          project: p,
          existing: e != null,
          canLocate: widget.onLocate != null,
        ),
      ),
    );
    if (result != null && mounted) {
      final locate = result.remove('_locate') as String?;
      final list = objects(t, 'entries');
      if (result['delete'] == true) {
        list.removeWhere((i) => i['id'] == result['id']);
      } else if (e == null) {
        list.add(result);
      } else {
        list[list.indexOf(e)] = result;
      }
      widget.store.changed();
      if (e == null && result['delete'] != true && knowledgeScroll.hasClients) {
        knowledgeScroll.jumpTo(0);
      }
      setState(() {
        personalIndex = null;
        category = '';
        if (e == null && result['delete'] != true) {
          knowledgeSearch.clear();
          query = '';
          if (knowledgeScope == _KnowledgeScope.catalog ||
              (initial != null && t['worldRecords'] == true)) {
            knowledgeScope = _KnowledgeScope.personal;
          }
        }
      });
      if (locate != null) widget.onLocate?.call(locate);
    }
  }
}

class EntryEditor extends StatefulWidget {
  final Json draft, project;
  final bool existing;
  final bool canLocate;
  const EntryEditor({
    super.key,
    required this.draft,
    required this.project,
    required this.existing,
    this.canLocate = false,
  });
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  late Json d = widget.draft;
  late final fields = {
    for (final k in ['title', 'category', 'tags', 'body'])
      k: TextEditingController(text: d[k]),
  };
  String? error;

  Future<void> chooseLinks() async {
    final selected = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => _EntryLinksPage(
          project: widget.project,
          selected: Set<String>.from(d['links']),
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() => d['links'] = selected.toList());
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void save({String? locate}) {
    if (fields['title']!.text.trim().isEmpty) {
      setState(() => error = '请填写资料标题');
      return;
    }
    for (final e in fields.entries) {
      d[e.key] = e.value.text;
    }
    if ((d['category'] as String).trim().isEmpty) d['category'] = '未分类';
    d['updated'] = now();
    Navigator.pop(context, locate == null ? d : {...d, '_locate': locate});
  }

  @override
  Widget build(BuildContext context) => EditorShell(
    title: '资料编辑',
    error: error,
    onBack: () {
      if (!widget.existing &&
          fields.values.every((controller) => controller.text.trim().isEmpty) &&
          (d['links'] as List).isEmpty) {
        Navigator.pop(context);
      } else {
        save();
      }
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in {
          'title': '标题 *',
          'category': '分类',
          'tags': '标签（逗号分隔）',
          'body': '正文',
        }.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: TextField(
              controller: fields[e.key],
              decoration: InputDecoration(labelText: e.value),
              minLines: e.key == 'body' ? 8 : 1,
              maxLines: e.key == 'body' ? null : 1,
            ),
          ),
        section('关联剧情或人物'),
        OutlinedButton.icon(
          onPressed: chooseLinks,
          icon: const Icon(Icons.link),
          label: Text('选择关联 · 已选 ${(d['links'] as List).length} 项'),
        ),
        if (widget.canLocate) ...[
          for (final key in ['plotNodes', 'people'])
            for (final item in objects(widget.project, key))
              if ((d['links'] as List).contains(item['id']))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    key == 'people'
                        ? Icons.person_outline
                        : Icons.account_tree_outlined,
                  ),
                  title: Text(item['title']),
                  subtitle: Text(key == 'people' ? '在关系网定位' : '在剧情网定位'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => save(locate: item['id'] as String),
                ),
        ],
        if (widget.existing)
          TextButton.icon(
            onPressed: () async {
              if (await confirm(context, '删除资料？', '此条正文将永久删除。') &&
                  context.mounted) {
                Navigator.pop(context, {'id': d['id'], 'delete': true});
              }
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('删除资料'),
          ),
      ],
    ),
  );
}

class _EntryLinksPage extends StatefulWidget {
  final Json project;
  final Set<String> selected;

  const _EntryLinksPage({required this.project, required this.selected});

  @override
  State<_EntryLinksPage> createState() => _EntryLinksPageState();
}

class _EntryLinksPageState extends State<_EntryLinksPage> {
  late final items = [
    for (final n in objects(widget.project, 'plotNodes'))
      (id: n['id'] as String, title: n['title'] as String, kind: '剧情节点'),
    for (final n in objects(widget.project, 'people'))
      (id: n['id'] as String, title: n['title'] as String, kind: '人物'),
  ];
  String query = '';
  bool selectedOnly = false;

  @override
  Widget build(BuildContext context) {
    final matches = items
        .where(
          (item) =>
              (!selectedOnly || widget.selected.contains(item.id)) &&
              item.title.toLowerCase().contains(query),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('选择关联'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, widget.selected),
            child: const Text('完成'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: TextField(
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
              decoration: const InputDecoration(
                labelText: '搜索人物或节点',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          SwitchListTile(
            title: Text('仅显示已选 · ${widget.selected.length} 项'),
            value: selectedOnly,
            onChanged: (value) => setState(() => selectedOnly = value),
          ),
          Expanded(
            child: matches.isEmpty
                ? Center(
                    child: Text(items.isEmpty ? '当前小说还没有人物或剧情节点' : '没有匹配的关联项'),
                  )
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final item = matches[index];
                      return CheckboxListTile(
                        title: Text(item.title),
                        subtitle: Text(item.kind),
                        value: widget.selected.contains(item.id),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            widget.selected.add(item.id);
                          } else {
                            widget.selected.remove(item.id);
                          }
                        }),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
