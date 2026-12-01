import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:plot_calculator/domain.dart';
import 'package:plot_calculator/expression.dart';
import 'package:plot_calculator/store.dart';

class MemoryRepository implements Repository {
  String? value;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String data) async {
    if (fail) throw Exception('disk full');
    value = data;
  }
}

Json example() {
  final p = project('测试');
  seed(p);
  return p;
}

void main() {
  test('large multi-line plot validates and rejects cross-line cycles and duplicates', () {
    final data = emptyData();
    final p = objects(data, 'projects').single;
    seed(p);
    final nodes = objects(p, 'plotNodes');
    final template = nodes.first;
    nodes
      ..clear()
      ..addAll([
        for (var i = 0; i < 1800; i++) {...template, 'id': 'dag-node-$i'},
      ]);
    final edges = objects(p, 'plotEdges');
    edges
      ..clear()
      ..addAll([
        for (var i = 0; i < 1799; i++)
          {
            'id': 'dag-edge-$i',
            'from': 'dag-node-$i',
            'to': 'dag-node-${i + 1}',
            'type': '主线',
            'note': '',
          },
        {
          'id': 'parallel',
          'from': 'dag-node-0',
          'to': 'dag-node-1',
          'type': '暗线',
          'note': '',
        },
      ]);
    expect(validateBackup(backup(data)), hasLength(1));
    final cycle = {
      'id': 'cycle',
      'from': 'dag-node-1799',
      'to': 'dag-node-0',
      'type': '伏笔',
      'note': '',
    };
    expect(() => validateEdge(p, cycle, false), throwsFormatException);
    edges.add(cycle);
    expect(() => validateBackup(backup(data)), throwsFormatException);
    edges.removeLast();
    edges.add({...edges.first, 'id': 'duplicate'});
    expect(() => validateBackup(backup(data)), throwsFormatException);
  });

  test('manuscript draft survives backups and rejects invalid storage', () {
    final data = emptyData();
    final p = objects(data, 'projects').single;
    final t = newTool('manuscript')..['name'] = '章节草稿';
    t['manuscriptDraft'] = {
      'text': '草稿\n续写',
      'filename': '章节.txt',
      'sourceChanged': true,
    };
    objects(p, 'tools').add(t);
    (p['small'] as List).add(t['id']);
    final imported = remapImport(backup(data)).single;
    final copied = objects(imported, 'tools').last;
    expect(copied['manuscriptDraft'], t['manuscriptDraft']);
    t['manuscriptDraft']['text'] = 7;
    expect(() => validateBackup(backup(data)), throwsFormatException);
  });

  test('project copy preserves links and single-project export excludes other novels', () {
    final data = emptyData();
    final original = objects(data, 'projects').single;
    seed(original);
    final plot = objects(original, 'plotNodes').first;
    final person = objects(original, 'people').first;
    original['relationView']['focus'] = person['id'];
    final book = objects(
      original,
      'tools',
    ).firstWhere((tool) => tool['name'] == '知识库');
    final entry = objects(book, 'entries').first;
    entry['links'] = [plot['id'], person['id']];
    final calculator = objects(
      original,
      'tools',
    ).firstWhere((tool) => tool['type'] == 'calculator');
    final input = objects(calculator, 'inputs').first;
    calculator['runtime'] = <String, dynamic>{
      input['id'] as String: plot['id'],
    };
    final snapshot = jsonEncode(original);
    final copy = duplicateProject((
      project: original,
      settings: data['settings'] as Json,
      name: '独立副本',
    ));
    final copiedPlot = objects(copy, 'plotNodes').first;
    final copiedPerson = objects(copy, 'people').first;
    final copiedBook = objects(
      copy,
      'tools',
    ).firstWhere((tool) => tool['name'] == '知识库');
    expect(copy['id'], isNot(original['id']));
    expect(copy['name'], '独立副本');
    expect(copiedPlot['id'], isNot(plot['id']));
    expect(copiedPerson['id'], isNot(person['id']));
    expect(copy['relationView']['focus'], copiedPerson['id']);
    final copiedCalculator = objects(
      copy,
      'tools',
    ).firstWhere((tool) => tool['type'] == 'calculator');
    final copiedInput = objects(copiedCalculator, 'inputs').first;
    expect(copiedCalculator['runtime'][copiedInput['id']], plot['id']);
    expect(objects(copiedBook, 'entries').first['links'], [
      copiedPlot['id'],
      copiedPerson['id'],
    ]);
    copiedPlot['title'] = '改动只在副本';
    expect(jsonEncode(original), snapshot);
    objects(data, 'projects').add(copy);
    validateBackup(backup(data));
    final encoded = encodeBackup({
      'settings': data['settings'],
      'projects': [copy],
    });
    final exported = validateBackup(jsonDecode(utf8.decode(encoded)));
    expect(exported.map((item) => item['name']), ['独立副本']);
  });

  test('previous local snapshot survives corruption and recovery preserves the damaged data', () async {
    final primary = MemoryRepository(),
        previous = MemoryRepository(),
        damaged = MemoryRepository();
    final repository = RecoveryRepository(primary, previous, damaged);
    final store = await AppStore.load(repository);
    store.current['name'] = '可恢复版本';
    expect(await store.save(), true);
    final good = primary.value;
    expect(previous.value, good);
    store.current['name'] = '最新版本';
    expect(await store.save(), true);
    expect(previous.value, good);
    primary.value = '{damaged';
    await expectLater(AppStore.load(repository), throwsFormatException);
    expect(await AppStore.recoveryProjectCount(repository), 1);
    primary.fail = true;
    await expectLater(AppStore.recover(repository), throwsException);
    expect(primary.value, '{damaged');
    expect(previous.value, good);
    expect(damaged.value, '{damaged');
    primary.fail = false;
    final recovered = await AppStore.recover(repository);
    expect(recovered.current['name'], '可恢复版本');
    expect((await AppStore.load(repository)).current['name'], '可恢复版本');
    expect(damaged.value, '{damaged');
  });

  test(
    'recovery does not replace a valid primary and guards a missing one',
    () async {
      final primary = MemoryRepository(),
          previous = MemoryRepository(),
          damaged = MemoryRepository();
      final repository = RecoveryRepository(primary, previous, damaged);
      final store = await AppStore.load(repository);
      await store.save();
      store.current['name'] = '当前小说';
      await store.save();
      expect((await AppStore.recover(repository)).current['name'], '当前小说');
      expect(damaged.value, isNull);
      primary.value = null;
      await expectLater(AppStore.load(repository), throwsFormatException);
      expect((await AppStore.recover(repository)).current['name'], '我的故事');
    },
  );

  test('new home has knowledge and inspiration libraries', () {
    final p = objects(emptyData(), 'projects').first;
    final tools = objects(p, 'tools');
    expect(
      (p['large'] as List)
          .map((id) => tools.firstWhere((t) => t['id'] == id)['name'])
          .toList(),
      ['知识库', '灵感库'],
    );
    expect(tools.map((t) => t['type']), [
      'knowledge',
      'knowledge',
      'currency',
      'realm',
    ]);
    expect(p['small'], tools.skip(2).map((t) => t['id']).toList());
    expect(tools.first['worldRecords'], true);
    expect(tools.last['worldRecords'], isNull);
  });
  test('legacy library contents merge and tools occupy only one location', () {
    final p = objects(emptyData(), 'projects').single;
    final tools = objects(p, 'tools');
    final primary = tools.first;
    final old = newTool('knowledge')..['name'] = '旧资料库';
    final entry = <String, dynamic>{'id': uid(), 'title': '旧设定'};
    objects(old, 'entries').add(entry);
    tools.add(old);
    final folder = objects(p, 'folders').first['items'] as List;
    folder.addAll([primary['id'], old['id']]);
    (p['small'] as List).add(primary['id']);
    expect(installHome(p), true);
    expect(objects(primary, 'entries'), [entry]);
    expect(tools.where((t) => t['type'] == 'knowledge').length, 2);
    expect(
      toolLocations(p)
          .expand((ids) => ids)
          .where((id) => id == primary['id'])
          .length,
      1,
    );
    expect(installHome(p), false);
  });
  test('v2 upgrade adds the catalog without replacing personal entries or shortcuts', () {
    final p = example()..['homeRevision'] = 2;
    final library = objects(p, 'tools').firstWhere((t) => t['name'] == '知识库');
    library.remove('worldRecords');
    final entries = jsonEncode(objects(library, 'entries'));
    p['large'] = <String>[];

    expect(installHome(p), true);
    expect(library['worldRecords'], true);
    expect(jsonEncode(objects(library, 'entries')), entries);
    expect(p['large'], isEmpty);
    expect(installHome(p), false);
  });
  test(
    'legacy home migration preserves tools, contents and references',
    () async {
      final repo = MemoryRepository();
      final data = emptyData(), p = objects(data, 'projects').first;
      final t = newTool('calculator')..addAll({'name': '旧计算器', 'formula': '7'});
      p['tools'] = <Json>[t];
      p['large'] = [t['id']];
      p['small'] = [];
      p.remove('homeRevision');
      objects(p, 'folders').first['items'] = [t['id']];
      repo.value = jsonEncode(data);
      final loaded = await AppStore.load(repo);
      expect(objects(loaded.current, 'tools').first['id'], t['id']);
      expect(objects(loaded.current, 'tools').first['formula'], '7');
      expect(loaded.current['small'], isNot(contains(t['id'])));
      expect((loaded.current['small'] as List).length, 2);
      expect(objects(loaded.current, 'folders').first['items'], [t['id']]);
      final ids = List.from(loaded.current['large']);
      final again = await AppStore.load(repo);
      expect(again.current['large'], ids);
      again.current['large'] = [t['id']];
      await again.save();
      expect((await AppStore.load(repo)).current['large'], [t['id']]);
    },
  );
  group('restricted expressions', () {
    final samples = {
      '-2^2': -4.0,
      '2^3^2': 512.0,
      '(-2)^2': 4.0,
      '2^-2': .25,
      'sqrt(2^2+3^2+4^2)': 5.385164807134504,
      'max(1,abs(-4),min(8,9))': 8.0,
      '1.5e2 + .25': 150.25,
    };
    for (final sample in samples.entries) {
      test(
        sample.key,
        () => expect(
          Expression(sample.key, {}).evaluate(),
          closeTo(sample.value, 1e-12),
        ),
      );
    }
    for (final formula in [
      '1/0',
      'sqrt(-1)',
      '0^0',
      '1e309',
      '2^999999',
      'a+2',
      'pow(2,3)',
      'sqrt(1,2)',
      'min(2)',
      '(2+3',
      '2;exit()',
      '2**3',
      '1 2',
      '',
    ]) {
      test(
        'reject $formula',
        () => expect(
          () => Expression(formula, {}).evaluate(),
          throwsFormatException,
        ),
      );
    }
    test('resource limits', () {
      expect(
        () => Expression('${'(' * 60}1${')' * 60}', {}).evaluate(),
        throwsFormatException,
      );
      expect(
        () => Expression('1' * 2049, {}).evaluate(),
        throwsFormatException,
      );
    });
    test('syntax validation continues beyond domain errors', () {
      for (final source in [
        '1/0+missing',
        'sqrt(-1)+unknown(2)',
        '1/(a-a)+)',
      ]) {
        expect(
          () => Expression(source, {'a': 1}, syntaxOnly: true).evaluate(),
          throwsFormatException,
        );
      }
    });
  });
  test('calculator and adjustment share definition and precision', () {
    final p = example();
    final ts = objects(p, 'tools');
    final calc = ts.first;
    final runtime = {
      for (final i in objects(calc, 'inputs'))
        i['id'] as String: i['default'].toString(),
    };
    expect(calculate(calc, runtime).toStringAsFixed(2), '5.39');
    expect(
      () => calculate(calc, {...runtime, runtime.keys.first: ''}),
      throwsFormatException,
    );
    final adj = ts.firstWhere((t) => t['type'] == 'adjustment');
    expect(
      calculate(adj, {
        for (final i in objects(adj, 'inputs'))
          i['id'] as String: i['default'].toString(),
      }).toStringAsFixed(1),
      '7.0',
    );
    final id = objects(adj, 'inputs').first['id'];
    expect(
      () => calculate(adj, {
        for (final i in objects(adj, 'inputs'))
          i['id'] as String: i['id'] == id ? '1.5' : i['default'].toString(),
      }),
      throwsFormatException,
    );
  });
  test('tool references, duplicate variables and invalid formula blocked', () {
    final t = objects(example(), 'tools').first;
    validateTool(t);
    objects(t, 'inputs')[1]['variable'] = 'a';
    expect(() => validateTool(t), throwsFormatException);
    objects(t, 'inputs')[1]['variable'] = 'b';
    t['formula'] = '1/(a-a)+undefined';
    expect(() => validateTool(t), throwsFormatException);
  });
  test('four branches, four merges, components and isolated node survive', () {
    final p = example();
    final nodes = objects(p, 'plotNodes'), edges = objects(p, 'plotEdges');
    expect(edges.where((e) => e['from'] == nodes.first['id']).length, 4);
    expect(edges.where((e) => e['to'] == nodes[5]['id']).length, 4);
    expect(
      edges.where(
        (e) => e['to'] == nodes.last['id'] || e['from'] == nodes.last['id'],
      ),
      isEmpty,
    );
    for (final e in edges) {
      validateEdge(p, e, false, excluding: e['id']);
    }
    final back = {
      'id': uid(),
      'from': nodes[5]['id'],
      'to': nodes[0]['id'],
      'type': '主线',
      'note': '',
    };
    expect(() => validateEdge(p, back, false), throwsFormatException);
    expect(() => validateEdge(p, edges.first, false), throwsFormatException);
  });
  test('one bidirectional line accepts two independent names per pair', () {
    final p = example();
    final people = objects(p, 'people'), edges = objects(p, 'relations');
    final a = people[0]['id'], b = people[1]['id'];
    edges.clear();
    final e = {
      'id': uid(),
      'from': a,
      'to': b,
      'forward': 'mentor',
      'reverse': '',
    };
    validateEdge(p, e, true);
    edges.add(e);
    expect(
      () => validateEdge(p, {...e, 'from': b, 'to': a}, true),
      throwsFormatException,
    );
    expect(
      () => validateEdge(
        p,
        {...e, 'reverse': 4},
        true,
        excluding: e['id'] as String,
      ),
      throwsFormatException,
    );
    validateEdge(
      p,
      {...e, 'reverse': 'student'},
      true,
      excluding: e['id'] as String,
    );
  });
  test(
    'old parallel relations merge with direction and focus preserved',
    () async {
      final repo = MemoryRepository();
      final data = emptyData();
      final p = objects(data, 'projects').single;
      seed(p);
      final people = objects(p, 'people'), edges = objects(p, 'relations');
      final a = people[0]['id'], b = people[1]['id'];
      p['relationView']['focus'] = a;
      final legacy = {
        'id': uid(),
        'from': a,
        'to': b,
        'type': relationTypes.first,
        'directed': true,
        'strength': 50.0,
        'note': 'mentor',
      };
      edges
        ..clear()
        ..addAll([
          legacy,
          {...legacy, 'id': uid(), 'from': b, 'to': a, 'note': 'student'},
          {...legacy, 'id': uid(), 'directed': false, 'note': 'ally'},
        ]);
      final imported = remapImport(backup(data));
      final store = await AppStore.load(repo);
      expect(await store.importProjects(imported), true);
      final pair = objects(store.current, 'relations').single;
      expect(pair['forward'], 'mentor / ally');
      expect(pair['reverse'], 'student');
      expect(store.current['relationView']['focus'], pair['from']);
      expect(pair['from'], isNot(a));
      validateBackup(backup(store.data));
      expect(migrateRelations(store.current), false);
      repo.value = jsonEncode(data);
      final loaded = await AppStore.load(repo);
      expect(
        objects(loaded.current, 'relations').single['forward'],
        'mentor / ally',
      );
    },
  );
  test('deleting node cleans edges and KB links but preserves other nodes', () {
    final p = example();
    final id = objects(p, 'plotNodes').first['id'];
    final e = objects(objects(p, 'tools')[1], 'entries').first;
    e['links'] = [id];
    removeNode(p, id, false);
    expect(objects(p, 'plotNodes').length, 8);
    expect(
      objects(p, 'plotEdges').where((e) => e['from'] == id || e['to'] == id),
      isEmpty,
    );
    expect(e['links'], isEmpty);
  });
  test('deleting tool cleans shortcuts and folder references', () {
    final p = example();
    final tools = objects(p, 'tools');
    final id = tools.first['id'], count = tools.length;
    removeTool(p, id);
    expect((p['large'] as List).contains(id), false);
    expect((p['small'] as List).contains(id), false);
    expect((objects(p, 'folders').first['items'] as List).contains(id), false);
    expect(objects(p, 'tools').length, count - 1);
  });
  test(
    'backup roundtrip remaps all references, preserves text and settings',
    () {
      final d = emptyData();
      final p = objects(d, 'projects').first;
      seed(p);
      final node = objects(p, 'plotNodes').first;
      final t = objects(p, 'tools').first;
      final input = objects(t, 'inputs').first;
      t['runtime'] = {input['id']: '7'};
      final entry = objects(objects(p, 'tools')[1], 'entries').first;
      entry['body'] = '中文正文\n${node['id']}';
      entry['links'] = [node['id']];
      final b = backup(d);
      validateBackup(b);
      final imported = remapImport(jsonDecode(jsonEncode(b)));
      final ip = imported.first;
      expect(ip['id'], isNot(p['id']));
      expect(objects(ip, 'plotNodes').first['id'], isNot(node['id']));
      expect(
        objects(objects(ip, 'tools')[1], 'entries').first['body'],
        entry['body'],
      );
      expect(objects(objects(ip, 'tools')[1], 'entries').first['links'], [
        objects(ip, 'plotNodes').first['id'],
      ]);
      expect(
        objects(ip, 'tools').first['runtime'].keys.single,
        objects(objects(ip, 'tools').first, 'inputs').first['id'],
      );
      validateBackup({...b, 'projects': imported});
    },
  );
  for (final corrupt in [
    'version',
    'edge',
    'shortcut',
    'coordinate',
    'variable',
    'duplicate',
    'setting',
  ]) {
    test('reject corrupt backup: $corrupt', () {
      final d = emptyData();
      final p = objects(d, 'projects').first;
      seed(p);
      switch (corrupt) {
        case 'version':
          d['schemaVersion'] = 2;
        case 'edge':
          objects(p, 'plotEdges').first['to'] = 'missing';
        case 'shortcut':
          p['small'] = ['missing'];
        case 'coordinate':
          objects(p, 'people').first['x'] = 'bad';
        case 'variable':
          objects(objects(p, 'tools').first, 'inputs')[1]['variable'] = 'a';
        case 'duplicate':
          objects(p, 'people')[1]['id'] = objects(p, 'people')[0]['id'];
        case 'setting':
          d['settings']['autoSave'] = 'true';
      }
      expect(() => validateBackup(d), throwsA(anything));
    });
  }
  test('save failure, retry and reload preserve committed content', () async {
    final r = MemoryRepository();
    final s = await AppStore.load(r);
    s.settings['autoSave'] = false;
    seed(s.current);
    r.fail = true;
    s.changed();
    expect(await s.save(), false);
    expect(s.dirty, true);
    expect(s.status, contains('失败'));
    r.fail = false;
    expect(await s.save(), true);
    final reloaded = await AppStore.load(r);
    expect(reloaded.current['tools'], s.current['tools']);
    expect(s.status, '已保存');
  });
  test('concurrent autosaves persist newest snapshot', () async {
    final r = MemoryRepository();
    final s = await AppStore.load(r);
    for (var i = 0; i < 20; i++) {
      s.current['name'] = '编辑 $i';
      s.changed();
    }
    await s.save();
    expect((await AppStore.load(r)).current['name'], '编辑 19');
    expect(s.dirty, false);
  });
  test('failed import is atomic', () async {
    final r = MemoryRepository();
    final s = await AppStore.load(r);
    await s.save();
    final before = jsonEncode(s.data);
    r.fail = true;
    expect(await s.importProjects([example()]), false);
    expect(jsonEncode(s.data), before);
    expect(r.value, before);
  });
  test('200 nodes and 400 edges validate and roundtrip', () {
    final clock = Stopwatch()..start();
    final d = emptyData(), p = objects(d, 'projects').first;
    final nodes = objects(p, 'plotNodes');
    for (var i = 0; i < 200; i++) {
      nodes.add({
        'id': uid(),
        'title': '事件 $i',
        'body': '',
        'chapter': '',
        'role': '',
        'age': '',
        'type': '主线',
        'x': (i % 20) * 220.0,
        'y': (i ~/ 20) * 170.0,
        'created': now(),
        'updated': now(),
      });
    }
    final edges = objects(p, 'plotEdges');
    for (var i = 0; i < 200; i++) {
      for (var j = i + 1; j < 200 && j <= i + 3 && edges.length < 400; j++) {
        edges.add({
          'id': uid(),
          'from': nodes[i]['id'],
          'to': nodes[j]['id'],
          'type': '主线',
          'note': '',
        });
      }
    }
    expect(edges.length, 400);
    validateBackup(backup(d));
    expect(objects(remapImport(backup(d)).first, 'plotNodes').length, 200);
    clock.stop();
    // ignore: avoid_print
    print(
      '200 nodes / 400 edges validate + remap: ${clock.elapsedMilliseconds} ms (host only)',
    );
  });
}
