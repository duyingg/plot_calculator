import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plot_calculator/domain.dart';
import 'package:plot_calculator/graph.dart';
import 'package:plot_calculator/main.dart';
import 'package:plot_calculator/store.dart';

import 'domain_test.dart' show MemoryRepository, example;

class GatedRepository implements Repository {
  final gate = Completer<void>();
  final writes = <String>[];
  String? value;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String data) async {
    writes.add(data);
    if (writes.length == 1) await gate.future;
    if (fail) throw Exception('storage failure');
    value = data;
  }
}

class CountingRepository extends MemoryRepository {
  int count = 0;
  @override
  Future<void> write(String data) {
    count++;
    return super.write(data);
  }
}

void main() {
  test(
    'twenty edits during a write persist newest data with two writes',
    () async {
      final repo = GatedRepository();
      final store = AppStore(repo, emptyData());
      for (var i = 0; i < 20; i++) {
        store.current['name'] = '编辑 $i';
        store.changed();
      }
      final flush = store.save();
      expect(repo.writes.length, 1);
      repo.gate.complete();
      expect(await flush, true);
      expect(repo.writes.length, 2);
      expect(store.dirty, false);
      expect((await AppStore.load(repo)).current['name'], '编辑 19');
    },
  );
  test('unchanged saves skip writes, including after restart', () async {
    final repo = GatedRepository()..gate.complete();
    final s = AppStore(repo, emptyData());
    await s.save();
    await s.save();
    await s.save();
    final loaded = await AppStore.load(repo);
    await loaded.save();
    expect(repo.writes.length, 1);
  });
  test(
    'reverting to in-flight contents discards superseded pending save',
    () async {
      final repo = GatedRepository();
      final store = AppStore(repo, emptyData());
      final name = store.current['name'];
      final first = store.save();
      store.current['name'] = 'temporary';
      store.save();
      store.current['name'] = name;
      final finalSave = store.save();
      repo.gate.complete();
      expect(await first, true);
      expect(await finalSave, true);
      expect(repo.writes.length, 1);
      expect(store.dirty, false);
    },
  );
  test(
    'failed coalesced write reports failure and retry writes latest data',
    () async {
      final repo = GatedRepository()..fail = true;
      final s = AppStore(repo, emptyData());
      s.current['name'] = 'earlier';
      final first = s.save();
      s.current['name'] = 'latest';
      final last = s.save();
      repo.gate.complete();
      expect(await first, false);
      expect(await last, false);
      expect(s.dirty, true);
      expect(s.status, contains('失败'));
      repo.fail = false;
      expect(await s.save(), true);
      expect((await AppStore.load(repo)).current['name'], 'latest');
    },
  );
  test(
    'import waits for pending saves and commits a complete project set',
    () async {
      final repo = GatedRepository();
      final store = AppStore(repo, emptyData());
      store.current['name'] = 'first';
      store.save();
      store.current['name'] = 'latest';
      store.save();
      final imported = store.importProjects([example()]);
      expect(store.busy, true);
      expect(await store.save(), false);
      repo.gate.complete();
      expect(await imported, true);
      expect(store.busy, false);
      final persisted = jsonDecode(repo.value!);
      expect(persisted['projects'].length, 2);
      expect(persisted['projects'][0]['name'], 'latest');
    },
  );
  test(
    'preparation failure and empty import release the transaction lock',
    () async {
      final s = AppStore(MemoryRepository(), emptyData());
      await s.save();
      final before = jsonEncode(s.data);
      expect(await s.importProjects([]), false);
      expect(s.busy, false);
      expect(
        await s.importProjects([
          {'bad': Object()},
        ]),
        false,
      );
      expect(s.busy, false);
      expect(jsonEncode(s.data), before);
      expect(await s.save(), true);
    },
  );
  test(
    'tiny slider steps retain magnitude and common fractions stay readable',
    () {
      expect(parameterText(1e-12), '1e-12');
      expect(parameterText(.1 + .2), '0.3');
      expect(parameterText(20), '20');
    },
  );
  test('long edges hit between samples at high zoom', () {
    final p = edgePath({'x': 0, 'y': 0}, {'x': 4000, 'y': 0}, 0);
    expect(
      distanceToEdge(p, const Offset(1234.56, 50), radius: 16 / 3),
      lessThan(.01),
    );
    expect(
      distanceToEdge(p, const Offset(1234.56, 70), radius: 16 / 3),
      greaterThan(16 / 3),
    );
  });
  test('curved and parallel edges select their drawn geometry', () {
    final p = edgePath({'x': 0, 'y': 0}, {'x': 4000, 'y': 1600}, 2);
    final metric = p.computeMetrics().first,
        point = p
            .computeMetrics()
            .first
            .getTangentForOffset(p.computeMetrics().first.length * .371)!
            .position;
    expect(metric.length, greaterThan(3000));
    expect(distanceToEdge(p, point, radius: 5), lessThan(.5));
    expect(
      distanceToEdge(
        edgePath({'x': 0, 'y': 0}, {'x': 4000, 'y': 1600}, 0),
        point,
        radius: 5,
      ),
      greaterThan(5),
    );
  });
  test('empty and degenerate edge geometry never throws', () {
    expect(distanceToEdge(Path(), Offset.zero), double.infinity);
    expect(
      distanceToEdge(
        Path()
          ..moveTo(10, 10)
          ..lineTo(10, 10),
        const Offset(10, 10),
      ),
      double.infinity,
    );
  });
  testWidgets(
    'input autosaves without adding history and flushes on background',
    (tester) async {
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = CountingRepository();
      final store = AppStore(repo, emptyData());
      seed(store.current);
      await tester.pumpWidget(StoryApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('向量模长').first);
      await tester.pumpAndSettle();
      final t = objects(store.current, 'tools').first;
      final id = objects(t, 'inputs').first['id'];
      await tester.enterText(find.byType(TextField).first, '6');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(
        (await AppStore.load(repo)).current['tools'][0]['runtime'][id],
        '6',
      );
      expect(t['history'], isEmpty);
      await tester.enterText(find.byType(TextField).first, '9');
      await tester.pump(const Duration(milliseconds: 50));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump();
      expect(t['runtime'][id], '9');
      expect(
        (await AppStore.load(repo)).current['tools'][0]['runtime'][id],
        '9',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final writesBeforeRepeat = repo.count;
      await tester.tap(find.text('向量模长').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect((t['history'] as List).length, 1);
      expect(repo.count, writesBeforeRepeat);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  testWidgets('legacy manual preference still uses automatic persistence', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = MemoryRepository();
    final store = AppStore(repo, emptyData());
    seed(store.current);
    store.settings['autoSave'] = false;
    await tester.pumpWidget(StoryApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('向量模长').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '6');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('保存当前输入'), findsNothing);
    expect(repo.value, isNotNull);
    final t = objects((await AppStore.load(repo)).current, 'tools').first;
    expect(t['runtime'].values.first, '6');
    expect(objects(t, 'inputs').first['default'], 2.0);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
