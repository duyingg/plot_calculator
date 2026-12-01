import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'expression.dart';
import 'manuscript.dart' show manuscriptMaxLength;

typedef Json = Map<String, dynamic>;
String uid() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random.secure().nextInt(1 << 30).toRadixString(36)}';
String now() => DateTime.now().toIso8601String();
T clone<T>(T value) => jsonDecode(jsonEncode(value)) as T;
const plotTypes = ['主线', '暗线', '伏笔'];
const relationTypes = ['亲属', '合作', '冲突', '未知'];
const graphLineStyles = {'straight': '直线', 'curve': '弧线', 'orthogonal': '直角折线'};
const fontSizes = {'small': '小', 'normal': '标准', 'large': '大', 'larger': '特大'};

bool leftHanded(Json settings) =>
    settings['experimentalFeatures'] == true && settings['leftHanded'] == true;
String parameterText(num value) {
  if (!value.isFinite) throw const FormatException('参数不是有效数值');
  return double.parse(value.toStringAsPrecision(15))
      .toString()
      .replaceFirst(RegExp(r'\.0$'), '');
}

List<Json> objects(Json data, String key) => (data[key] as List).cast<Json>();
Json project(String name) => {
  'id': uid(),
  'name': name,
  'created': now(),
  'updated': now(),
  'tools': <Json>[],
  'folders': <Json>[
    {'id': uid(), 'name': '创作工具', 'items': <dynamic>[]},
  ],
  'large': <dynamic>[],
  'small': <dynamic>[],
  'plotNodes': <Json>[],
  'plotEdges': <Json>[],
  'people': <Json>[],
  'relations': <Json>[],
  'plotView': <String, dynamic>{},
  'relationView': <String, dynamic>{},
};
Json emptyData() {
  final p = project('我的故事');
  installHome(p);
  return {
    'schemaVersion': 1,
    'active': p['id'],
    'settings': {
      'theme': 'system',
      'dense': false,
      'autoSave': true,
      'defaultMode': '主线',
      'graphLineStyle': 'curve',
      'fontSize': 'normal',
      'experimentalFeatures': false,
      'leftHanded': false,
    },
    'projects': [p],
  };
}

/// One-time home migration; existing tools and content are preserved.
bool installHome(Json p) {
  final installed = _installDefaultHome(p);
  final tools = objects(p, 'tools');
  final libraries = tools.where((t) => t['type'] == 'knowledge').toList();
  var changed = installed;
  Json library(String role, int icon, int color) {
    final existing =
        libraries.where((t) => t['libraryRole'] == role).firstOrNull ??
        libraries
            .where((t) => t['libraryRole'] == null && t['name'] == role)
            .firstOrNull ??
        libraries
            .where(
              (t) =>
                  t['libraryRole'] == null &&
                  (role == '知识库' ? t['worldRecords'] == true : t['icon'] == 5),
            )
            .firstOrNull;
    final t =
        existing ??
        (newTool('knowledge')
          ..addAll({'name': role, 'icon': icon, 'color': color}));
    if (existing == null) {
      tools.add(t);
      (p['small'] as List).add(t['id']);
    }
    if (t['libraryRole'] != role ||
        t['name'] != role ||
        role == '知识库' && t['worldRecords'] != true) {
      t['libraryRole'] = role;
      t['name'] = role;
      if (role == '知识库') t['worldRecords'] = true;
      changed = true;
    }
    return t;
  }

  final knowledge = library('知识库', 1, 0);
  final inspiration = library('灵感库', 5, 1);
  for (final extra in libraries) {
    if (extra == knowledge || extra == inspiration) continue;
    final target = extra['name'] == '灵感库' || extra['libraryRole'] == '灵感库'
        ? inspiration
        : knowledge;
    objects(target, 'entries').addAll(objects(extra, 'entries'));
    removeTool(p, extra['id']);
    changed = true;
  }
  final remaining = tools.map((t) => t['id']).toSet();
  for (final items in toolLocations(p)) {
    final previous = items.length;
    items.removeWhere((id) => !remaining.remove(id));
    changed = changed || items.length != previous;
  }
  if (remaining.isNotEmpty) {
    (p['small'] as List).addAll(remaining);
    changed = true;
  }
  return changed;
}

Iterable<List> toolLocations(Json p) sync* {
  yield p['large'] as List;
  for (final folder in objects(p, 'folders')) {
    yield folder['items'] as List;
  }
  yield p['small'] as List;
}

bool moveTool(Json p, String id, List destination, {String? before}) {
  if (id == before) return false;
  if (destination == p['large'] &&
      destination.length >= 4 &&
      !destination.contains(id)) {
    final origin = toolLocations(p)
        .where((items) => items.contains(id))
        .firstOrNull;
    if (origin == null || before == null || !destination.contains(before)) {
      return false;
    }
    origin[origin.indexOf(id)] = before;
    destination[destination.indexOf(before)] = id;
    return true;
  }
  for (final items in toolLocations(p)) {
    items.removeWhere((item) => item == id);
  }
  final index = destination.indexOf(before);
  destination.insert(index < 0 ? destination.length : index, id);
  return true;
}

bool _installDefaultHome(Json p) {
  if (p['homeRevision'] == 4) return false;
  final tools = objects(p, 'tools');
  void addCalculators() {
    for (final (type, name, icon, color) in [
      ('currency', '货币贬值计算', 0, 2),
      ('realm', '境界实力计算', 2, 3),
    ]) {
      if (tools.any((t) => t['type'] == type)) continue;
      final tool = newTool(type)
        ..addAll({'name': name, 'icon': icon, 'color': color});
      tools.add(tool);
      (p['small'] as List).add(tool['id']);
    }
    p['homeRevision'] = 4;
  }

  if (p['homeRevision'] == 3) {
    addCalculators();
    return true;
  }
  if (p['homeRevision'] == 2) {
    final knowledge = tools
        .where((t) => t['type'] == 'knowledge' && t['name'] == '知识库')
        .firstOrNull;
    if (knowledge != null) knowledge['worldRecords'] = true;
    addCalculators();
    return true;
  }
  Json library(String name, int icon, int color) {
    final existing = tools
        .where((t) => t['type'] == 'knowledge' && t['name'] == name)
        .firstOrNull;
    if (existing != null) return existing;
    final t = newTool('knowledge')
      ..addAll({'name': name, 'icon': icon, 'color': color});
    tools.add(t);
    return t;
  }

  final knowledge = library('知识库', 1, 0), inspiration = library('灵感库', 5, 1);
  knowledge['worldRecords'] = true;
  final large = <String>[knowledge['id'], inspiration['id']];
  p['small'] = <dynamic>{
    ...(p['small'] as List),
    ...(p['large'] as List),
  }.where((id) => !large.contains(id)).toList();
  p['large'] = large;
  addCalculators();
  return true;
}

bool isFormulaTool(Json tool) =>
    tool['type'] == 'calculator' || tool['type'] == 'adjustment';

Json newTool(String type) => {
  'id': uid(),
  'name': '',
  'description': '',
  'type': type,
  'icon': 0,
  'color': 0,
  'inputs': <Json>[],
  'formula': '',
  'precision': 2,
  'resultName': '计算结果',
  'unit': '',
  'runtime': <String, dynamic>{},
  'entries': <Json>[],
  'history': <Json>[],
  'updated': now(),
};
Json inputDefinition([String variable = 'a']) => {
  'id': uid(),
  'variable': variable,
  'label': variable,
  'default': 0.0,
  'unit': '',
  'min': null,
  'max': null,
  'step': 1.0,
  'integer': false,
  'required': true,
};
double calculate(Json tool, Map<String, dynamic> runtime) {
  final values = <String, double>{};
  for (final i in objects(tool, 'inputs')) {
    final raw = runtime[i['id']];
    if (raw == null || raw.toString().trim().isEmpty) {
      if (i['required'] == true) throw FormatException('请填写${i['label']}');
      if (i['default'] == null) throw FormatException('${i['label']}没有默认值');
    }
    final v = double.tryParse(
      (raw == null || raw.toString().trim().isEmpty ? i['default'] : raw)
          .toString(),
    );
    if (v == null || !v.isFinite) throw FormatException('${i['label']}不是有效数值');
    if (i['integer'] == true && v != v.roundToDouble()) {
      throw FormatException('${i['label']}需要整数');
    }
    if (i['min'] != null && v < i['min'] || i['max'] != null && v > i['max']) {
      throw FormatException('${i['label']}超出范围');
    }
    if (tool['type'] == 'adjustment') {
      final ticks = (v - (i['min'] as num)) / (i['step'] as num);
      if ((ticks - ticks.round()).abs() > 1e-6) {
        throw FormatException('${i['label']}不符合步长 ${i['step']}');
      }
    }
    values[i['variable']] = v;
  }
  return Expression(
    formulaSource(tool['formula']),
    values,
    allowManyVariables: true,
  ).evaluate();
}

void validateTool(Json t) {
  if ((t['name'] as String).trim().isEmpty) {
    throw const FormatException('工具名称不能为空');
  }
  if (![
    'calculator',
    'adjustment',
    'knowledge',
    'currency',
    'realm',
    'series',
    'manuscript',
  ].contains(t['type'])) {
    throw const FormatException('未知工具类型');
  }
  final draft = t['manuscriptDraft'];
  if (draft != null &&
      (t['type'] != 'manuscript' ||
          draft is! Json ||
          draft['text'] is! String ||
          (draft['text'] as String).length > manuscriptMaxLength ||
          (draft.containsKey('filename') && draft['filename'] is! String) ||
          (draft.containsKey('sourceChanged') &&
              draft['sourceChanged'] is! bool))) {
    throw const FormatException('章节草稿格式无效或正文超过 30 万字符');
  }
  if (!isFormulaTool(t)) {
    final state = t['workbench'];
    if (state == null) return;
    if (state is! Json) throw const FormatException('计算项数据格式无效');
    final groups = switch (t['type']) {
      'realm' => const {'major': 2, 'minor': 2},
      'series' => const {'values': 1},
      _ => const <String, int>{},
    };
    for (final entry in state.entries) {
      final minimum = groups[entry.key];
      final value = entry.value;
      if (minimum != null
          ? value is! List ||
                value.length < minimum ||
                value.any((v) => v is! String)
          : value is! String) {
        throw const FormatException('计算项数据格式无效');
      }
    }
    return;
  }
  if (t['precision'] is! int || t['precision'] < 0 || t['precision'] > 10) {
    throw const FormatException('小数位数为 0–10');
  }
  final inputs = objects(t, 'inputs');
  final names = <String>{};
  for (final i in inputs) {
    final n = i['variable'] as String;
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(n) ||
        Expression.functions.contains(n) ||
        !names.add(n)) {
      throw const FormatException('变量名重复、保留或格式错误');
    }
    if ((i['label'] as String).trim().isEmpty) {
      throw const FormatException('输入项名称不能为空');
    }
    if (i['min'] != null && i['max'] != null && i['min'] > i['max']) {
      throw const FormatException('最小值不能大于最大值');
    }
    if (t['type'] == 'adjustment' &&
        (i['min'] is! num ||
            i['max'] is! num ||
            i['min'] >= i['max'] ||
            i['step'] is! num ||
            i['step'] <= 0)) {
      throw const FormatException('调整参数需要有效范围与正步长');
    }
    if (i['default'] != null) {
      final v = i['default'] as num;
      if (!v.isFinite ||
          i['min'] != null && v < i['min'] ||
          i['max'] != null && v > i['max']) {
        throw const FormatException('默认值超出范围');
      }
      if (i['integer'] == true && v != v.roundToDouble()) {
        throw const FormatException('整数输入项的默认值不是整数');
      }
      if (t['type'] == 'adjustment') {
        final ticks = (v - i['min']) / i['step'];
        if ((ticks - ticks.round()).abs() > 1e-6) {
          throw const FormatException('默认值不符合步长');
        }
      }
    }
  }
  // Validate syntax and variable references independently of sample domain values.
  final vars = {for (final i in inputs) i['variable'] as String: 1.0};
  Expression(
    formulaSource(t['formula']),
    vars,
    syntaxOnly: true,
    allowManyVariables: true,
  ).evaluate();
}

bool sameRelationPair(Json a, Json b) =>
    a['from'] == b['from'] && a['to'] == b['to'] ||
    a['from'] == b['to'] && a['to'] == b['from'];

bool hasRelationNames(Json edge) =>
    edge.containsKey('forward') || edge.containsKey('reverse');

bool migrateRelations(Json p) {
  final edges = objects(p, 'relations');
  if (edges.every(hasRelationNames)) return false;
  final pairs = <(String, String), Json>{};
  final names = <String, (Set<String>, Set<String>)>{};
  for (final edge in edges) {
    final a = edge['from'] as String, b = edge['to'] as String;
    final key = a.compareTo(b) < 0 ? (a, b) : (b, a);
    final pair = pairs.putIfAbsent(
      key,
      () => {'id': edge['id'], 'from': a, 'to': b},
    );
    final (forward, reverse) = names.putIfAbsent(
      pair['id'],
      () => (<String>{}, <String>{}),
    );
    final same = a == pair['from'];
    final first = (edge['forward'] ?? edge['note'] ?? '') as String;
    final second = (edge['reverse'] ?? '') as String;
    if (first.trim().isNotEmpty) (same ? forward : reverse).add(first.trim());
    if (second.trim().isNotEmpty) (same ? reverse : forward).add(second.trim());
  }
  edges
    ..clear()
    ..addAll(
      pairs.values.map((edge) {
        final (forward, reverse) = names[edge['id']]!;
        return {
          ...edge,
          'forward': forward.join(' / '),
          'reverse': reverse.join(' / '),
        };
      }),
    );
  return true;
}

void validateEdge(Json p, Json edge, bool relation, {String? excluding}) {
  final nodes = objects(p, relation ? 'people' : 'plotNodes');
  final (from, to) = _edgeEndpoints(
    edge,
    nodes.map((n) => n['id'] as String).toSet(),
  );
  final allEdges = objects(p, relation ? 'relations' : 'plotEdges');
  final edges = allEdges.where((e) => e['id'] != excluding);
  if (relation) {
    _validateRelationFields(edge);
    if (edges.any((e) => sameRelationPair(e, edge))) {
      throw const FormatException('两人之间已有一条关系线');
    }
    return;
  }
  if (!plotTypes.contains(edge['type'])) throw const FormatException('剧情类型无效');
  if (edges.any(
    (e) =>
        e['from'] == edge['from'] &&
        e['to'] == edge['to'] &&
        e['type'] == edge['type'],
  )) {
    throw const FormatException('该类型和方向的连线已存在');
  }
  final outgoing = <String, List<String>>{};
  for (final e in edges) {
    (outgoing[e['from']] ??= []).add(e['to']);
  }
  final visited = <String>{to};
  final pending = <String>[to];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (id == from) throw const FormatException('这条连线会形成剧情闭环');
    for (final next in outgoing[id] ?? const <String>[]) {
      if (visited.add(next)) pending.add(next);
    }
  }
}

(String, String) _edgeEndpoints(Json edge, Set<String> nodes) {
  final from = edge['from'], to = edge['to'];
  if (from is! String ||
      to is! String ||
      !nodes.contains(from) ||
      !nodes.contains(to)) {
    throw const FormatException('连接对象不存在');
  }
  if (from == to) throw const FormatException('不能连接自身');
  return (from, to);
}

void _validateRelationFields(Json edge, {bool allowLegacy = false}) {
  if (hasRelationNames(edge)) {
    if (edge['forward'] is! String || edge['reverse'] is! String) {
      throw const FormatException('关系名称无效');
    }
    return;
  }
  final strength = edge['strength'];
  if (!allowLegacy ||
      edge['note'] is! String ||
      !relationTypes.contains(edge['type']) ||
      edge['directed'] is! bool ||
      strength is! num ||
      !strength.isFinite ||
      strength < 0 ||
      strength > 100) {
    throw const FormatException('关系属性无效');
  }
}

void removeNode(Json p, String id, bool relation) {
  objects(
    p,
    relation ? 'people' : 'plotNodes',
  ).removeWhere((n) => n['id'] == id);
  objects(
    p,
    relation ? 'relations' : 'plotEdges',
  ).removeWhere((e) => e['from'] == id || e['to'] == id);
  for (final t in objects(p, 'tools')) {
    for (final e in objects(t, 'entries')) {
      (e['links'] as List).remove(id);
    }
  }
}

void removeTool(Json p, String id) {
  objects(p, 'tools').removeWhere((t) => t['id'] == id);
  (p['large'] as List).removeWhere((i) => i == id);
  (p['small'] as List).removeWhere((i) => i == id);
  for (final f in objects(p, 'folders')) {
    (f['items'] as List).remove(id);
  }
}

Json backup(Json data) => {
  'schemaVersion': 1,
  'exportedAt': now(),
  'settings': clone<Json>(data['settings']),
  'projects': clone<List>(data['projects']),
};

Uint8List encodeBackup(Json data) =>
    Uint8List.fromList(utf8.encode(jsonEncode(backup(data))));

Json duplicateProject(({Json project, Json settings, String name}) request) {
  final copy = remapImport({
    'schemaVersion': 1,
    'settings': request.settings,
    'projects': [request.project],
  }).single;
  final time = now();
  return copy..addAll({'name': request.name, 'created': time, 'updated': time});
}

List<Json> validateBackup(dynamic raw) {
  if (raw is! Json ||
      raw['schemaVersion'] != 1 ||
      raw['projects'] is! List ||
      (raw['projects'] as List).isEmpty ||
      raw['settings'] is! Json) {
    throw const FormatException('备份格式无效或版本不兼容');
  }
  final s = raw['settings'] as Json;
  if (!['system', 'light', 'dark'].contains(s['theme']) ||
      s['dense'] is! bool ||
      s['autoSave'] is! bool ||
      !plotTypes.contains(s['defaultMode']) ||
      (s.containsKey('fontSize') && !fontSizes.containsKey(s['fontSize'])) ||
      (s.containsKey('experimentalFeatures') &&
          s['experimentalFeatures'] is! bool) ||
      (s.containsKey('leftHanded') && s['leftHanded'] is! bool) ||
      (s.containsKey('graphLineStyle') &&
          !graphLineStyles.containsKey(s['graphLineStyle']))) {
    throw const FormatException('备份设置无效');
  }
  final allIds = <String>{};
  void id(Json o) {
    if (o['id'] is! String ||
        (o['id'] as String).isEmpty ||
        !allIds.add(o['id'])) {
      throw const FormatException('对象 ID 缺失或重复');
    }
  }

  void string(Json o, String k) {
    if (o[k] is! String) throw FormatException('字段 $k 类型无效');
  }

  void list(Json o, String k) {
    if (o[k] is! List) throw FormatException('字段 $k 类型无效');
  }

  final projects = (raw['projects'] as List).cast<Json>();
  for (final p in projects) {
    id(p);
    string(p, 'name');
    string(p, 'created');
    string(p, 'updated');
    for (final k in [
      'tools',
      'folders',
      'large',
      'small',
      'plotNodes',
      'plotEdges',
      'people',
      'relations',
    ]) {
      list(p, k);
    }
    if ((p['name'] as String).trim().isEmpty ||
        (p['large'] as List).length > 4) {
      throw const FormatException('项目名称或首页布局无效');
    }
    for (final key in ['plotView', 'relationView']) {
      if (p[key] is! Json) throw const FormatException('画布状态无效');
      final v = p[key] as Json;
      if (key == 'relationView' &&
          v.containsKey('focus') &&
          v['focus'] is! String) {
        throw const FormatException('聚焦角色无效');
      }
      for (final k in ['x', 'y', 'scale']) {
        if (v.containsKey(k) && (v[k] is! num || !(v[k] as num).isFinite)) {
          throw const FormatException('视口数值无效');
        }
      }
      if (v.containsKey('scale') && (v['scale'] < .1 || v['scale'] > 3)) {
        throw const FormatException('视口缩放无效');
      }
      if (v.containsKey('mode') &&
          !(key == 'plotView' ? plotTypes : ['全部', ...relationTypes]).contains(
            v['mode'],
          )) {
        throw const FormatException('画布模式无效');
      }
    }
    final nodeIds = <String>{};
    final plotIds = <String>{}, peopleIds = <String>{};
    for (final key in ['plotNodes', 'people']) {
      for (final n in objects(p, key)) {
        id(n);
        nodeIds.add(n['id']);
        (key == 'plotNodes' ? plotIds : peopleIds).add(n['id']);
        for (final k in [
          'title',
          'body',
          'chapter',
          'role',
          'age',
          'created',
          'updated',
        ]) {
          string(n, k);
        }
        if ((n['title'] as String).trim().isEmpty) {
          throw const FormatException('节点名称为空');
        }
        if (n.containsKey('locked') && n['locked'] is! bool) {
          throw const FormatException('节点锁定状态无效');
        }
        if (key == 'plotNodes' && !plotTypes.contains(n['type'])) {
          throw const FormatException('节点类型无效');
        }
        for (final k in ['x', 'y']) {
          if (n[k] is! num ||
              !(n[k] as num).isFinite ||
              n[k] < 0 ||
              n[k] > 4800) {
            throw const FormatException('节点坐标无效');
          }
        }
      }
    }
    final plotKeys = <(String, String, String)>{};
    final outgoing = <String, List<String>>{};
    final incoming = {for (final id in plotIds) id: 0};
    for (final e in objects(p, 'plotEdges')) {
      id(e);
      string(e, 'note');
      final (from, to) = _edgeEndpoints(e, plotIds);
      final type = e['type'];
      if (type is! String || !plotTypes.contains(type)) {
        throw const FormatException('剧情类型无效');
      }
      if (!plotKeys.add((from, to, type))) {
        throw const FormatException('该类型和方向的连线已存在');
      }
      (outgoing[from] ??= []).add(to);
      incoming[to] = incoming[to]! + 1;
    }
    final ready = incoming.entries
        .where((e) => e.value == 0)
        .map((e) => e.key)
        .toList();
    var visited = 0;
    while (ready.isNotEmpty) {
      final current = ready.removeLast();
      visited++;
      for (final next in outgoing[current] ?? const <String>[]) {
        final remaining = incoming[next]! - 1;
        incoming[next] = remaining;
        if (remaining == 0) ready.add(next);
      }
    }
    if (visited != plotIds.length) throw const FormatException('这条连线会形成剧情闭环');
    final relationPairs = <(String, String)>{};
    for (final e in objects(p, 'relations')) {
      id(e);
      final (from, to) = _edgeEndpoints(e, peopleIds);
      _validateRelationFields(e, allowLegacy: true);
      if (hasRelationNames(e) &&
          !relationPairs.add(
            from.compareTo(to) < 0 ? (from, to) : (to, from),
          )) {
        throw const FormatException('两人之间已有一条关系线');
      }
    }
    final toolIds = <String>{};
    for (final t in objects(p, 'tools')) {
      id(t);
      toolIds.add(t['id']);
      for (final k in [
        'name',
        'description',
        'type',
        'formula',
        'resultName',
        'unit',
        'updated',
      ]) {
        string(t, k);
      }
      if (t['icon'] is! int ||
          t['icon'] < 0 ||
          t['icon'] > 5 ||
          t['color'] is! int ||
          t['color'] < 0 ||
          t['color'] > 3 ||
          t['runtime'] is! Json) {
        throw const FormatException('工具外观或输入状态无效');
      }
      for (final k in ['inputs', 'entries', 'history']) {
        list(t, k);
      }
      for (final i in objects(t, 'inputs')) {
        id(i);
        for (final k in ['variable', 'label', 'unit']) {
          string(i, k);
        }
        for (final k in ['default', 'min', 'max', 'step']) {
          if (i[k] != null && (i[k] is! num || !(i[k] as num).isFinite)) {
            throw const FormatException('参数数值无效');
          }
        }
        if (i['required'] is! bool || i['integer'] is! bool) {
          throw const FormatException('参数类型无效');
        }
      }
      validateTool(t);
      final inputIds = objects(t, 'inputs').map((i) => i['id']).toSet();
      for (final k in (t['runtime'] as Json).keys) {
        if (!inputIds.contains(k) || t['runtime'][k] is! String) {
          throw const FormatException('运行输入引用无效');
        }
      }
      for (final e in objects(t, 'entries')) {
        id(e);
        for (final k in ['title', 'category', 'tags', 'body', 'updated']) {
          string(e, k);
        }
        list(e, 'links');
        if (!(e['links'] as List).every(nodeIds.contains)) {
          throw const FormatException('资料关联失效');
        }
      }
      for (final h in objects(t, 'history')) {
        string(h, 'time');
        string(h, 'result');
      }
    }
    for (final key in ['large', 'small']) {
      if (!(p[key] as List).every(toolIds.contains)) {
        throw const FormatException('快捷入口引用失效');
      }
    }
    for (final f in objects(p, 'folders')) {
      id(f);
      string(f, 'name');
      list(f, 'items');
      if (!(f['items'] as List).every(toolIds.contains)) {
        throw const FormatException('文件夹引用失效');
      }
    }
  }
  return projects;
}

List<Json> remapImport(dynamic raw) {
  final validated = validateBackup(raw);
  final projects = clone<List>(validated).cast<Json>();
  final map = <String, String>{};
  void collect(dynamic o) {
    if (o is Map) {
      if (o['id'] is String) map[o['id']] = uid();
      o.values.forEach(collect);
    }
    if (o is List) {
      o.forEach(collect);
    }
  }

  collect(projects);
  dynamic remap(dynamic o) {
    if (o is String) return map[o] ?? o;
    if (o is List) return o.map(remap).toList();
    if (o is Map) {
      return <String, dynamic>{
        for (final entry in o.entries)
          (map[entry.key] ?? entry.key) as String: remap(entry.value),
      };
    }
    return o;
  }

  // Rewrite only identity/reference fields, preserving user text even if it equals an ID.
  for (final p in projects) {
    p['id'] = map[p['id']];
    p['name'] = '${p['name']}（导入）';
    final relationView = p['relationView'] as Json;
    final focus = map[relationView.remove('focus')];
    if (focus != null) relationView['focus'] = focus;
    for (final key in ['large', 'small']) {
      p[key] = remap(p[key]);
    }
    for (final key in ['plotNodes', 'people']) {
      for (final n in objects(p, key)) {
        n['id'] = map[n['id']];
      }
    }
    for (final key in ['plotEdges', 'relations']) {
      for (final e in objects(p, key)) {
        for (final k in ['id', 'from', 'to']) {
          e[k] = map[e[k]];
        }
      }
    }
    for (final f in objects(p, 'folders')) {
      f['id'] = map[f['id']];
      f['items'] = remap(f['items']);
    }
    for (final t in objects(p, 'tools')) {
      t['id'] = map[t['id']];
      t['runtime'] = <String, dynamic>{
        for (final input in (t['runtime'] as Json).entries)
          map[input.key]!: input.value,
      };
      for (final i in objects(t, 'inputs')) {
        i['id'] = map[i['id']];
      }
      for (final e in objects(t, 'entries')) {
        e['id'] = map[e['id']];
        e['links'] = remap(e['links']);
      }
    }
  }
  return projects;
}

void seed(Json p) {
  objects(p, 'tools').clear();
  for (final f in objects(p, 'folders')) {
    (f['items'] as List).clear();
  }
  p.remove('homeRevision');
  final calc = newTool('calculator')
    ..addAll({
      'name': '向量模长',
      'formula': 'sqrt(a^2+b^2+c^2)',
      'description': '平方和开方 · 示例工具',
    });
  calc['inputs'] = [
    for (var i = 0; i < 3; i++)
      inputDefinition(String.fromCharCode(97 + i))..['default'] = i + 2.0,
  ];
  final adj = newTool('adjustment')
    ..addAll({
      'name': '场景张力',
      'formula': '(a+b+c)/3',
      'precision': 1,
      'icon': 2,
      'color': 2,
      'description': '自定义参数平均值 · 示例',
    });
  adj['inputs'] = [
    for (var i = 0; i < 3; i++)
      inputDefinition(String.fromCharCode(97 + i))..addAll({
        'label': ['目标阻力', '时间压力', '信息差'][i],
        'default': [8.0, 6.0, 7.0][i],
        'min': 0.0,
        'max': 10.0,
      }),
  ];
  final kb = newTool('knowledge')
    ..addAll({'name': '知识库', 'icon': 1, 'color': 0});
  kb['entries'] = <Json>[
    {
      'id': uid(),
      'title': '雾港与旧灯塔',
      'category': '地点',
      'tags': '雾港,灯塔',
      'body': '灯塔每晚十点熄灯。\n旧船道却仍有船只通行。',
      'links': <dynamic>[],
      'updated': now(),
    },
  ];
  objects(p, 'tools').addAll([calc, kb, adj]);
  p['large'] = [calc['id'], kb['id'], adj['id']];
  p['small'] = [calc['id'], adj['id'], kb['id']];
  Json node(String title, double x, double y, String type) => {
    'id': uid(),
    'title': title,
    'body': '',
    'chapter': '',
    'role': '',
    'age': '',
    'type': type,
    'x': x,
    'y': y,
    'created': now(),
    'updated': now(),
  };
  final ns = [
    node('一封匿名来信', 200, 120, '主线'),
    node('前往旧灯塔', 30, 320, '主线'),
    node('调查失踪船员', 270, 320, '暗线'),
    node('发现神秘符号', 510, 320, '伏笔'),
    node('追踪港口交易', 750, 320, '主线'),
    node('真相浮出水面', 280, 560, '主线'),
    node('另一个故事', 700, 650, '暗线'),
    node('新的线索', 700, 850, '暗线'),
    node('尚未连接的灵感', 50, 850, '伏笔'),
  ];
  objects(p, 'plotNodes').addAll(ns);
  for (final pair in [
    [0, 1],
    [0, 2],
    [0, 3],
    [0, 4],
    [1, 5],
    [2, 5],
    [3, 5],
    [4, 5],
    [6, 7],
  ]) {
    objects(p, 'plotEdges').add({
      'id': uid(),
      'from': ns[pair[0]]['id'],
      'to': ns[pair[1]]['id'],
      'type': ns[pair[0]]['type'],
      'note': '',
    });
  }
  final people = [
    node('林舟', 240, 150, '亲属'),
    node('苏晚', 30, 360, '合作'),
    node('陈默', 290, 360, '合作'),
    node('顾远', 550, 360, '冲突'),
    node('旧友', 700, 650, '未知'),
    node('旅人', 700, 850, '未知'),
    node('尚未相遇的人', 40, 700, '未知'),
  ];
  objects(p, 'people').addAll(people);
  for (final pair in [
    [0, 1],
    [0, 2],
    [0, 3],
    [1, 2],
    [4, 5],
  ]) {
    objects(p, 'relations').add({
      'id': uid(),
      'from': people[pair[0]]['id'],
      'to': people[pair[1]]['id'],
      'forward': '',
      'reverse': '',
    });
  }
  p['name'] = '雾港来信 · 示例';
  installHome(p);
}
