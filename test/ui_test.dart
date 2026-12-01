import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plot_calculator/domain.dart';
import 'package:plot_calculator/graph.dart';
import 'package:plot_calculator/main.dart';
import 'package:plot_calculator/store.dart';
import 'package:plot_calculator/tools.dart' show ToolEditor;
import 'package:plot_calculator/widgets.dart';

import 'domain_test.dart' show MemoryRepository;

class _DeferredRepository extends MemoryRepository {
  final result = Completer<String?>();

  @override
  Future<String?> read() => result.future;
}

void main() {
  testWidgets('startup shows loading before local data is available', (
    tester,
  ) async {
    final primary = _DeferredRepository();
    await tester.pumpWidget(
      StartupApp(
        repository: RecoveryRepository(
          primary,
          MemoryRepository(),
          MemoryRepository(),
        ),
      ),
    );
    expect(find.text('正在打开本机小说…'), findsOneWidget);
    primary.result.complete(jsonEncode(emptyData()));
    await tester.pumpAndSettle();
    expect(find.text('我的创作工具'), findsOneWidget);
    expect(find.text('正在打开本机小说…'), findsNothing);
  });

  testWidgets(
    'manuscript draft flushes on back and background, and clears explicitly',
    (tester) async {
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = MemoryRepository();
      final s = AppStore(repo, emptyData());
      final tool = newTool('manuscript')..['name'] = '字数计算器';
      objects(s.current, 'tools').add(tool);
      (s.current['small'] as List).add(tool['id']);
      await tester.pumpWidget(StoryApp(store: s));
      await tester.pumpAndSettle();
      Future<void> open() async {
        await tester.tap(find.text('字数计算器').first);
        await tester.pumpAndSettle();
      }

      final field = find.widgetWithText(TextField, '小说正文');
      await open();
      await tester.enterText(field, '第一版正文。');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tool['manuscriptDraft']['text'], '第一版正文。');
      await open();
      expect(tester.widget<TextField>(field).controller!.text, '第一版正文。');
      await tester.enterText(field, '切到后台前的修改。');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump();
      final reloaded = await AppStore.load(repo);
      expect(
        objects(reloaded.current, 'tools').last['manuscriptDraft']['text'],
        '切到后台前的修改。',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.tap(find.text('清空草稿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(tool.containsKey('manuscriptDraft'), false);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    },
  );

  testWidgets(
    'novel copy opens after it is saved and leaves the source intact',
    (tester) async {
      final repo = MemoryRepository();
      final store = AppStore(repo, emptyData());
      final source = store.current;
      await tester.pumpWidget(StoryApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的故事'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理小说'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建副本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      final result = find.text('我的故事（副本）');
      for (var i = 0; i < 100 && store.current['id'] == source['id']; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      expect(store.current['id'], isNot(source['id']));
      await tester.pumpAndSettle();
      expect(result, findsOneWidget);
      final reloaded = await AppStore.load(repo);
      expect(reloaded.projects.map((p) => p['name']), ['我的故事', '我的故事（副本）']);
      expect(reloaded.current['name'], '我的故事（副本）');
    },
  );

  testWidgets(
    'tool directory searches locations and moves existing tools only once',
    (tester) async {
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = AppStore(MemoryRepository(), emptyData());
      final p = store.current;
      final folder = objects(p, 'folders').first;
      final realm = objects(
        p,
        'tools',
      ).firstWhere((tool) => tool['type'] == 'realm');
      final currency = objects(
        p,
        'tools',
      ).firstWhere((tool) => tool['type'] == 'currency');
      await tester.pumpWidget(StoryApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部工具'));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, '搜索工具');
      await tester.enterText(search, '境界 小图标');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, realm['name']), findsOneWidget);
      expect(find.widgetWithText(ListTile, currency['name']), findsNothing);
      await tester.tap(find.byTooltip('管理工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移动到…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文件夹 · 创作工具'));
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的工具'), findsOneWidget);
      expect(folder['items'], [realm['id']]);
      expect(p['small'], isNot(contains(realm['id'])));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创作工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移入已有工具'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, realm['name']), findsNothing);
      await tester.enterText(search, '货币');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, currency['name']));
      await tester.pumpAndSettle();
      expect(folder['items'], [realm['id'], currency['id']]);
      expect(p['small'], isNot(contains(currency['id'])));
      await tester.tap(find.byTooltip('新建工具'));
      await tester.pumpAndSettle();
      expect(find.text('字数计算器'), findsNothing);
      expect(find.text('调整工具'), findsNothing);
      await tester.tap(find.text('数列计算'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择公式模板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('平均值 · 均值(a)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final created = objects(p, 'tools').last;
      expect(created['type'], 'series');
      expect(created['workbench']['formula'], '均值(a)');
      expect(folder['items'], contains(created['id']));
      expect(p['small'], isNot(contains(created['id'])));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('startup recovery previews the copy and waits for confirmation', (
    tester,
  ) async {
    final primary = MemoryRepository()..value = 'bad';
    final previous = MemoryRepository()..value = jsonEncode(emptyData());
    final damaged = MemoryRepository();
    AppStore? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: StartupRecovery(
          repository: RecoveryRepository(primary, previous, damaged),
          onOpen: (value) => opened = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('上次可用副本包含 1 部小说。'), findsOneWidget);
    await tester.tap(find.text('恢复上次副本'));
    await tester.pumpAndSettle();
    expect(primary.value, 'bad');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(opened?.current['name'], '我的故事');
    expect(damaged.value, 'bad');
  });

  testWidgets('linked material locates both graphs and opens from a node', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = AppStore(MemoryRepository(), emptyData());
    seed(store.current);
    final plot = objects(store.current, 'plotNodes').first;
    plot.addAll({'type': '伏笔', 'x': 4000.0, 'y': 4200.0});
    final person = objects(store.current, 'people').last;
    final book = objects(
      store.current,
      'tools',
    ).firstWhere((t) => t['name'] == '知识库');
    final entry = objects(book, 'entries').first;
    book['worldRecords'] = false;
    entry['links'] = [plot['id'], person['id']];
    await tester.pumpWidget(StoryApp(store: store));
    await tester.pumpAndSettle();
    Future<void> openEntry() async {
      await tester.tap(find.text('知识库'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, entry['title']));
      await tester.pumpAndSettle();
    }

    await openEntry();
    final plotLink = find.widgetWithText(ListTile, '在剧情网定位');
    await tester.ensureVisible(plotLink);
    await tester.tap(plotLink);
    await tester.pumpAndSettle();
    expect(find.text(plot['title']), findsOneWidget);
    expect(store.current['plotView']['mode'], '伏笔');
    await tester.tap(find.text(plot['title']));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看关联资料 · 1 条'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, entry['title']));
    await tester.pumpAndSettle();
    expect(find.text(entry['body']), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(NavigationDestination, '首页'));
    await tester.pumpAndSettle();
    await openEntry();
    final personLink = find.widgetWithText(ListTile, '在关系网定位');
    await tester.ensureVisible(personLink);
    await tester.tap(personLink);
    await tester.pumpAndSettle();
    expect(store.current['relationView']['focus'], person['id']);
    expect(find.text(person['title']), findsOneWidget);
    expect(objects(book, 'entries').single.containsKey('_locate'), false);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'large plot mounts nearby nodes and can locate an offscreen node',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = AppStore(MemoryRepository(), emptyData());
      seed(store.current);
      final nodes = objects(store.current, 'plotNodes');
      final template = {...nodes.first};
      nodes
        ..clear()
        ..addAll([
          {...template, 'id': 'nearby', 'title': '可见节点', 'x': 80.0, 'y': 170.0},
          for (var i = 0; i < 300; i++)
            {
              ...template,
              'id': 'distant-$i',
              'title': '远端节点 $i',
              if (i == 299) ...{'chapter': '灯塔篇', 'type': '伏笔'},
              'x': 1200.0 + i % 12 * 240,
              'y': 900.0 + i ~/ 12 * 130,
            },
        ]);
      objects(store.current, 'plotEdges').clear();
      store.current['plotView'] = {'x': 0, 'y': 0, 'scale': 3, 'mode': '主线'};
      await tester.pumpWidget(StoryApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '剧情网'));
      await tester.pumpAndSettle();
      expect(find.text('可见节点'), findsOneWidget);
      TransformationController view() => tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!;
      final initial = view().value.clone();
      expect(initial.getMaxScaleOnAxis(), lessThan(1));
      await tester.tap(find.byTooltip('适应全部内容'));
      await tester.pumpAndSettle();
      expect(view().value, initial);
      await tester.tap(find.byTooltip('定位节点'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '灯塔篇 299');
      await tester.pumpAndSettle();
      final result = find.widgetWithText(ListTile, '远端节点 299');
      expect(
        find.descendant(of: result, matching: find.text('伏笔')),
        findsOneWidget,
      );
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(store.current['plotView']['mode'], '伏笔');
      expect(store.current['plotView']['scale'], lessThan(2));
      expect(find.text('远端节点 299'), findsOneWidget);
      expect(find.text('可见节点'), findsNothing);
      expect(find.textContaining('远端节点').evaluate().length, lessThan(40));
      final target = find.text('远端节点 299');
      final center = tester.getCenter(target);
      tester.view.physicalSize = const Size(390, 1000);
      await tester.pumpAndSettle();
      expect(tester.getCenter(target).dy - center.dy, closeTo(78, 2));
      await tester.tap(find.text('远端节点 299'));
      await tester.pumpAndSettle();
      expect(find.byType(NodeEditor), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'novel library creates, searches and switches a persisted project',
    (tester) async {
      final repo = MemoryRepository();
      final s = AppStore(repo, emptyData());
      await tester.pumpWidget(StoryApp(store: s));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的故事'));
      await tester.pumpAndSettle();
      expect(find.text('小说项目'), findsOneWidget);
      await tester.tap(find.byTooltip('新建小说'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '第二部小说');
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(s.current['name'], '第二部小说');
      await tester.tap(find.text('第二部小说'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '搜索小说'), '我的');
      await tester.pumpAndSettle();
      expect(find.text('第二部小说'), findsNothing);
      await tester.tap(find.text('我的故事'));
      await tester.pumpAndSettle();
      final saved = await AppStore.load(repo);
      expect(saved.current['name'], '我的故事');
      expect(saved.projects.length, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('home drag moves a tool into one folder and delete removes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppStore(MemoryRepository(), emptyData());
    final folder = objects(s.current, 'folders').first;
    final tool = objects(
      s.current,
      'tools',
    ).firstWhere((t) => t['type'] == 'realm');
    final id = tool['id'];
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑布局'));
    await tester.pumpAndSettle();
    final dragged = find.byKey(ValueKey('drag-tool-$id'));
    final target = find.byKey(ValueKey("folder-shell-${folder['id']}"));
    void expectCornerBadge() {
      final icon = tester.getRect(find.byKey(ValueKey('tool-icon-$id')));
      final badge = tester.getRect(
        find.descendant(
          of: find.byTooltip('删除境界实力计算'),
          matching: find.byIcon(Icons.remove_circle),
        ),
      );
      expect(badge.center.dy, closeTo(icon.top, 1));
      expect(badge.center.dx, closeTo(icon.right - 6, 1));
      expect(
        badge.overlaps(
          Rect.fromCenter(center: icon.center, width: 18, height: 18),
        ),
        false,
      );
    }

    expectCornerBadge();
    Future<void> dragTo(Finder destination) async {
      final gesture = await tester.startGesture(tester.getCenter(dragged));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(destination));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    expect(find.text('小图标'), findsNothing);
    expect(find.text('大图标'), findsNothing);
    await dragTo(target);
    expect(folder['items'], [id]);
    expect(s.current['small'], isNot(contains(id)));
    expect(dragged, findsNothing);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(dragged, findsOneWidget);
    await dragTo(find.byKey(const ValueKey('small-drop')));
    expect(folder['items'], isEmpty);
    expect(s.current['small'], contains(id));
    await dragTo(target);
    expect(folder['items'], [id]);
    expectCornerBadge();
    await tester.tap(find.byTooltip('删除境界实力计算'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(folder['items'], isEmpty);
    expect(objects(s.current, 'tools').any((t) => t['id'] == id), false);
    expect(find.byTooltip('删除知识库'), findsNothing);
    expect(find.byTooltip('删除灵感库'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings scale text, open help, and gate left-handed layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = MemoryRepository();
    final s = AppStore(repo, emptyData());
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    expect(find.text('画布与保存'), findsNothing);
    expect(find.text('左手模式'), findsNothing);
    await tester.tap(find.text('标准'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('特大').last);
    await tester.pumpAndSettle();
    expect(
      MediaQuery.textScalerOf(tester.element(find.text('字号'))).scale(20),
      24,
    );
    await tester.tap(find.text('使用帮助'));
    await tester.pumpAndSettle();
    expect(find.text('首页与工具'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于我们'));
    await tester.pumpAndSettle();
    expect(find.text('开源许可'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('反馈与建议'));
    await tester.pumpAndSettle();
    expect(find.text('复制反馈'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('实验性功能'));
    await tester.tap(find.text('实验性功能'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('左手模式'));
    await tester.tap(find.text('左手模式'));
    await tester.pumpAndSettle();
    final settingsTab = find.widgetWithText(NavigationDestination, '设置');
    final homeTab = find.widgetWithText(NavigationDestination, '首页');
    expect(
      tester.getCenter(settingsTab).dx,
      lessThan(tester.getCenter(homeTab).dx),
    );
    final reloaded = await AppStore.load(repo);
    expect(leftHanded(reloaded.settings), true);
    expect(reloaded.settings['fontSize'], 'larger');
    await tester.ensureVisible(find.text('实验性功能'));
    await tester.tap(find.text('实验性功能'));
    await tester.pumpAndSettle();
    expect(find.text('左手模式'), findsNothing);
    expect(
      tester.getCenter(settingsTab).dx,
      greaterThan(tester.getCenter(homeTab).dx),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('minimal home and transparent folder preview', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppStore(MemoryRepository(), emptyData());
    final p = s.current;
    objects(p, 'folders').first['items'] = List.from(p['large']);
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    expect(find.text('知识库'), findsOneWidget);
    expect(find.text('灵感库'), findsOneWidget);
    expect(find.text('货币贬值计算'), findsOneWidget);
    expect(find.text('境界实力计算'), findsOneWidget);
    final folderId = objects(p, 'folders').first['id'];
    final shell = tester.widget<Container>(
      find.byKey(ValueKey('folder-shell-$folderId')),
    );
    expect((shell.decoration as BoxDecoration).color, Colors.transparent);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('folder-preview-$folderId')),
        matching: find.byType(ToolGlyph),
      ),
      findsNWidgets(2),
    );
    final big = tester
        .getSize(find.byKey(ValueKey('tool-icon-${p['large'][0]}')))
        .width;
    final small = tester
        .getSize(find.byKey(const ValueKey('add-tool-icon')))
        .width;
    expect(big / small, closeTo(1.5, .001));
    expect(find.textContaining('STORY ATELIER'), findsNothing);
    expect(find.text('继续上次创作'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  for (final width in [320.0, 390.0, 480.0]) {
    for (final dark in [false, true]) {
      testWidgets('four tabs width $width dark $dark text 1.3', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final s = AppStore(MemoryRepository(), emptyData());
        s.settings['theme'] = dark ? 'dark' : 'light';
        seed(s.current);
        await tester.pumpWidget(StoryApp(store: s));
        await tester.pumpAndSettle();
        expect(find.text('我的创作工具'), findsOneWidget);
        expect(tester.takeException(), isNull);
        for (final label in ['剧情网', '关系网', '设置', '首页']) {
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$label at $width');
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      });
    }
  }
  testWidgets('blank project creates calculator and uses saved formula', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppStore(MemoryRepository(), emptyData());
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('计算器'));
    await tester.pumpAndSettle();
    expect(find.text('说明'), findsNothing);
    expect(find.text('图标与颜色'), findsNothing);
    await tester.ensureVisible(find.text('添加变量'));
    await tester.tap(find.text('添加变量'));
    await tester.pumpAndSettle();
    expect(find.text('配置输入项'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, '工具名称 *'), '常量计算');
    await tester.enterText(find.widgetWithText(TextField, '标准表达式'), 'sqrt(29)');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputDecorator, '即时预览 · 默认值'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'tools').last['name'], '常量计算');
    expect(
      objects(objects(s.current, 'tools').last, 'inputs').single['variable'],
      'a1',
    );
    expect((s.current['large'] as List).length, 2);
    await tester.tap(find.text('常量计算').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('5.39'), findsWidgets);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final id = objects(s.current, 'tools').last['id'] as String;
    final large = s.current['large'] as List;
    final defaultId = large.first;
    expect(moveTool(s.current, id, large), true);
    s.changed();
    await tester.tap(find.byTooltip('编辑布局'));
    await tester.pumpAndSettle();
    final builtInIcon = tester.getRect(
      find.byKey(ValueKey('tool-icon-$defaultId')),
    );
    final customIcon = tester.getRect(find.byKey(ValueKey('tool-icon-$id')));
    expect(customIcon.top, builtInIcon.top);
    expect(customIcon.size, builtInIcon.size);
    expect(find.byTooltip('删除知识库'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  testWidgets('repeated Android back leaves invalid calculator draft unsaved', (
    tester,
  ) async {
    final draft = newTool('calculator')..['name'] = '未完成的计算器';
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            child: const Text('打开编辑页'),
            onPressed: () async {
              saved = await Navigator.of(context).push<Json>(
                MaterialPageRoute(
                  builder: (_) => ToolEditor(draft: draft, creating: true),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开编辑页'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ToolEditor), findsOneWidget);
    expect(find.textContaining('再按返回'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ToolEditor), findsNothing);
    expect(saved, isNull);
  });
  testWidgets('graph edit, connect, delete, undo and redo', (tester) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = MemoryRepository();
    final s = AppStore(repo, emptyData());
    (s.data['settings'] as Json)['autoSave'] = false;
    await s.save();
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧情网').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('暗'));
    await tester.pumpAndSettle();
    expect(s.current['plotView']['mode'], '暗线');
    expect(find.text('暗'), findsOneWidget);
    await tester.tap(find.text('新建剧情节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '事件标题 *'), '孤立事件');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'plotNodes').single['title'], '孤立事件');
    expect(objects(s.current, 'plotNodes').single['type'], '暗线');
    expect(jsonDecode(repo.value!).toString(), contains('孤立事件'));
    await tester.tap(find.byTooltip('适应全部内容').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('伏'));
    await tester.pumpAndSettle();
    final hidden = objects(s.current, 'plotNodes').single;
    final originalPosition = Offset(hidden['x'], hidden['y']);
    await tester.drag(find.text('孤立事件'), const Offset(30, 20));
    await tester.pumpAndSettle();
    expect(Offset(hidden['x'], hidden['y']), originalPosition);
    await tester.tap(find.text('孤立事件'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeEditor), findsNothing);
    expect(s.current['plotView']['mode'], '伏笔');
    await tester.drag(find.text('孤立事件'), const Offset(30, 20));
    await tester.pumpAndSettle();
    expect(Offset(hidden['x'], hidden['y']), isNot(originalPosition));
    await tester.tap(find.text('孤立事件'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeEditor), findsOneWidget);
    expect(s.current['plotView']['mode'], '暗线');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('锁定或解锁节点'));
    await tester.pumpAndSettle();
    expect(find.text('选择节点以锁定或解锁'), findsOneWidget);
    await tester.tap(find.text('孤立事件'));
    await tester.pumpAndSettle();
    expect(find.text('选择节点以锁定或解锁'), findsNothing);
    final node = objects(s.current, 'plotNodes').single;
    expect(node['locked'], true);
    final position = Offset(node['x'], node['y']);
    await tester.drag(find.text('孤立事件'), const Offset(45, 60));
    await tester.pumpAndSettle();
    expect(Offset(node['x'], node['y']), position);
    await tester.tap(find.text('孤立事件'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('删除'));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'plotNodes'), isEmpty);
    await tester.tap(find.byTooltip('撤销').first);
    await tester.pumpAndSettle();
    expect(objects(s.current, 'plotNodes').length, 1);
    await tester.tap(find.byTooltip('重做').first);
    await tester.pumpAndSettle();
    expect(objects(s.current, 'plotNodes'), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  testWidgets(
    'changing plot lanes clears pending connection and preserves node selection rules',
    (tester) async {
      tester.view.physicalSize = const Size(390, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = AppStore(MemoryRepository(), emptyData());
      seed(store.current);
      final nodes = objects(store.current, 'plotNodes');
      final template = nodes.first;
      nodes
        ..clear()
        ..addAll([
          {
            ...template,
            'id': 'origin',
            'title': '出发',
            'type': '主线',
            'x': 50,
            'y': 130,
          },
          {
            ...template,
            'id': 'clue',
            'title': '暗号',
            'type': '伏笔',
            'x': 50,
            'y': 280,
          },
        ]);
      final edges = objects(store.current, 'plotEdges')..clear();
      store.current['plotView'] = {'x': 0, 'y': 0, 'scale': 1, 'mode': '主线'};
      await tester.pumpWidget(StoryApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '剧情网'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连线'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('出发'));
      await tester.pumpAndSettle();
      expect(find.text('主线 · 出发 → 选择终点'), findsOneWidget);
      await tester.tap(find.text('伏'));
      await tester.pumpAndSettle();
      expect(find.text('连线'), findsOneWidget);
      expect(find.textContaining('选择终点'), findsNothing);
      await tester.tap(find.text('出发'));
      await tester.pumpAndSettle();
      expect(find.byType(NodeEditor), findsNothing);
      expect(edges, isEmpty);
      expect(store.current['plotView']['mode'], '伏笔');
      await tester.tap(find.text('出发'));
      await tester.pumpAndSettle();
      expect(find.byType(NodeEditor), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '暗线'));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(nodes.first['type'], '暗线');
      expect(store.current['plotView']['mode'], '暗线');
    },
  );

  test('new node uses the remaining visible slot or reports no space', () {
    const visible = Rect.fromLTWH(50, 100, 360, 100);
    const first = Rect.fromLTWH(50, 100, 180, 100);
    const second = Rect.fromLTWH(230, 100, 180, 100);
    expect(findNodeSpace(visible, [first], first.center), second.topLeft);
    expect(findNodeSpace(visible, [first, second], visible.center), isNull);
    expect(
      findNodeSpace(const Rect.fromLTWH(0, 0, 179, 100), [], Offset.zero),
      isNull,
    );
  });

  test(
    'plot search puts connected roots before isolated and downstream nodes',
    () {
      final nodes = [
        for (final id in ['downstream', 'isolated', 'root'])
          <String, dynamic>{'id': id},
      ];
      final edges = <Json>[
        {'from': 'root', 'to': 'downstream'},
      ];
      expect(plotSearchOrder(nodes, edges).map((node) => node['id']), [
        'root',
        'isolated',
        'downstream',
      ]);
    },
  );

  test('straight and orthogonal edges use their own hit-test geometry', () {
    final a = {'x': 0, 'y': 0};
    final b = {'x': 400, 'y': 200};
    final straight = edgePath(a, b, 0, style: 'straight');
    final orthogonal = edgePath(a, b, 0, style: 'orthogonal');
    expect(distanceToEdge(orthogonal, const Offset(200, 50)), closeTo(0, .01));
    expect(distanceToEdge(straight, const Offset(200, 50)), greaterThan(10));
  });

  test('relationship ring fits the viewport and groups overflow', () {
    const viewport = Size(292, 600);
    final people = [
      for (var i = 0; i < 26; i++) <String, dynamic>{'id': '$i'},
    ];
    final edges = [
      for (var i = 1; i < 24; i++) <String, dynamic>{'from': '0', 'to': '$i'},
      <String, dynamic>{'from': '1', 'to': '25'},
    ];
    final layout = buildRelationLayout(viewport, people, edges, '0', {});
    final screen = Rect.fromCenter(
      center:
          relationOrigin -
          relationScreenCenter(viewport) +
          viewport.center(Offset.zero),
      width: viewport.width,
      height: viewport.height,
    );
    final visible = [
      for (final entry in layout.cards.entries)
        if (entry.key != '24' && entry.key != '25') entry.value,
      layout.more!,
    ];
    for (var i = 0; i < visible.length; i++) {
      expect(screen.contains(visible[i].topLeft), true);
      expect(screen.contains(visible[i].bottomRight), true);
      for (final other in visible.skip(i + 1)) {
        expect(
          (visible[i].center - other.center).distance,
          greaterThanOrEqualTo((visible[i].width + other.width) / 2),
        );
      }
    }
    expect(layout.hidden, isNotEmpty);
    expect(layout.hidden.map((person) => person['id']), isNot(contains('24')));
    expect(layout.hidden.map((person) => person['id']), isNot(contains('25')));
    expect(screen.overlaps(layout.cards['24']!), false);
    expect(screen.overlaps(layout.cards['25']!), false);
    expect(layout.cards['0']!.width, greaterThan(visible[1].width));
    final ring = visible.skip(1).toList();
    final radius = (ring.first.center - relationOrigin).distance;
    for (final card in ring) {
      expect((card.center - relationOrigin).distance, closeTo(radius, .001));
    }
    expect(
      ring.take(ring.length - 1).every((card) => card.width == card.height),
      true,
    );
    expect(layout.hidden.length + visible.length - 2, 23);
  });

  testWidgets('new character is visible and can be linked without panning', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = MemoryRepository();
    final store = AppStore(repo, emptyData());
    seed(store.current);
    final people = objects(store.current, 'people');
    people.removeRange(1, people.length);
    objects(store.current, 'relations').clear();
    await tester.pumpWidget(StoryApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关系网').last);
    await tester.pumpAndSettle();
    final focus = find.text(people.first['title']);
    final center = tester.getCenter(focus);
    await tester.tap(find.text('连线'));
    await tester.pumpAndSettle();
    await tester.tap(focus);
    await tester.pumpAndSettle();
    await tester.tap(find.text('人物'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '姓名 *'), '新人物');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final added = find.text('新人物');
    expect(added.hitTestable(), findsOneWidget);
    expect(tester.getCenter(focus), center);
    await tester.tap(added);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'A → B 关系名称'), '旧识');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(objects(store.current, 'relations').single['to'], people.last['id']);
    expect(added.hitTestable(), findsOneWidget);
    expect(tester.getCenter(added).dx, closeTo(center.dx, 2));
    expect(tester.getCenter(added).dy, lessThan(center.dy - 90));
    expect(repo.value, contains('旧识'));
  });

  testWidgets('overflow relationships can be edited without changing focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = AppStore(MemoryRepository(), emptyData());
    seed(store.current);
    final people = objects(store.current, 'people');
    final focus = people.first;
    people.removeRange(1, people.length);
    final links = objects(store.current, 'relations')..clear();
    for (var i = 0; i < 18; i++) {
      final id = uid();
      people.add({...focus, 'id': id, 'title': '旁支人物$i'});
      links.add({
        'id': uid(),
        'from': focus['id'],
        'to': id,
        'forward': '同伴$i',
        'reverse': i.isEven ? '引路$i' : '',
      });
    }
    people.add({...focus, 'id': uid(), 'title': '独立人物'});
    await tester.pumpWidget(StoryApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关系网').last);
    await tester.pumpAndSettle();
    final names = find.byWidgetPredicate(
      (w) => w is Text && RegExp(r'^(同伴|引路)\d+$').hasMatch(w.data ?? ''),
    );
    final labelBounds = [
      for (var i = 0; i < names.evaluate().length; i++)
        tester.getRect(names.at(i)),
    ];
    expect(labelBounds.length, greaterThan(10));
    for (var i = 0; i < labelBounds.length; i++) {
      expect(labelBounds.skip(i + 1).any(labelBounds[i].overlaps), false);
    }
    await tester.tap(find.widgetWithText(FilledButton, '更多'));
    await tester.pumpAndSettle();
    expect(find.textContaining('更多相连角色'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '独立人物'), findsNothing);
    final buttons = find.byWidgetPredicate(
      (w) => w is IconButton && (w.tooltip?.startsWith('编辑与旁支人物') ?? false),
    );
    expect(buttons, findsWidgets);
    await tester.tap(buttons.first);
    await tester.pumpAndSettle();
    expect(find.byType(EdgeEditor), findsOneWidget);
    expect(find.text('完成'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'B → A 关系名称'), '向导');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(links.where((link) => link['reverse'] == '向导'), hasLength(1));
    expect(find.text(focus['title']).hitTestable(), findsOneWidget);
    expect(find.textContaining('更多相连角色'), findsNothing);
  });

  testWidgets('relationship returns save and a locked endpoint stays put', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = MemoryRepository();
    final s = AppStore(repo, emptyData());
    seed(s.current);
    final people = objects(s.current, 'people');
    people.removeRange(2, people.length);
    people[0].addAll({'x': 40.0, 'y': 140.0, 'locked': true});
    people[1].addAll({'x': 280.0, 'y': 300.0});
    objects(s.current, 'relations').clear();
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关系网').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换小说'), findsOneWidget);
    expect(find.text('聚焦角色'), findsOneWidget);
    expect(find.text('全部'), findsNothing);
    await tester.tap(find.text('连线').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(people[0]['title']));
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(365, 665), const Offset(-165, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text(people[1]['title']));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'A → B 关系名称'), '结盟');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'relations').single['forward'], '结盟');
    expect(objects(s.current, 'relations').single['reverse'], '');
    expect(find.text('结盟'), findsOneWidget);
    expect(repo.value, contains('结盟'));
    await tester.tap(find.text('取消').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('回到聚焦角色'));
    await tester.pumpAndSettle();
    final before = tester.getCenter(find.text(people[1]['title']));
    await tester.drag(find.text(people[1]['title']), const Offset(40, 30));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text(people[1]['title'])).dx,
      greaterThan(before.dx),
    );
    expect(people[1]['x'], 280);
    expect(people[0]['x'], 40);
    expect(people[0]['y'], 140);
    final canvas = find
        .byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is GraphPainter,
        )
        .last;
    final painter = tester.widget<CustomPaint>(canvas).painter! as GraphPainter;
    final cards = painter.relationCards!;
    final path = relationEdgePath(
      cards[people[0]['id']]!,
      cards[people[1]['id']]!,
      0,
    );
    final metric = path.computeMetrics().single;
    final point = metric.getTangentForOffset(metric.length / 2)!.position;
    await tester.tapAt(
      tester.renderObject<RenderBox>(canvas).localToGlobal(point),
    );
    await tester.pumpAndSettle();
    expect(find.text('编辑人物关系'), findsOneWidget);
    expect(find.text('单向线'), findsNothing);
    expect(find.text('关系强度'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'B → A 关系名称'), '盟友');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'relations').single['reverse'], '盟友');
    expect(
      tester.getCenter(find.text('结盟')).dy,
      lessThan(tester.getCenter(find.text('盟友')).dy),
    );
    final other = find.text(people[1]['title']);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.text('人物资料'), findsNothing);
    expect(s.current['relationView']['focus'], people[1]['id']);
    expect(s.current['relationView']['scale'], 1.0);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.text('人物资料'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  testWidgets('return from a valid tool form automatically persists changes', (
    tester,
  ) async {
    final s = AppStore(MemoryRepository(), emptyData());
    seed(s.current);
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('向量模长').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '工具名称 *'), '新工具名');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(
      objects(
        (await AppStore.load(s.repository)).current,
        'tools',
      ).first['name'],
      '新工具名',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  testWidgets('canvas connects nodes and persists drag', (tester) async {
    tester.view.physicalSize = const Size(480, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppStore(MemoryRepository(), emptyData());
    seed(s.current);
    final nodes = objects(s.current, 'plotNodes');
    nodes.removeRange(2, nodes.length);
    nodes[0]['x'] = 40.0;
    nodes[0]['y'] = 140.0;
    nodes[1]['x'] = 280.0;
    nodes[1]['y'] = 300.0;
    objects(s.current, 'plotEdges').clear();
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧情网').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('连线').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(nodes[0]['title']));
    await tester.pumpAndSettle();
    await tester.tap(find.text(nodes[1]['title']));
    await tester.pumpAndSettle();
    expect(objects(s.current, 'plotEdges').length, 1);
    await tester.tap(find.text('取消').first);
    await tester.pumpAndSettle();
    final before = nodes[0]['x'] as double;
    await tester.drag(find.text(nodes[0]['title']), const Offset(35, 10));
    await tester.pumpAndSettle();
    expect(nodes[0]['x'], greaterThan(before));
    await s.save();
    final reloaded = await AppStore.load(s.repository);
    expect(objects(reloaded.current, 'plotNodes').first['x'], nodes[0]['x']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  testWidgets(
    'knowledge search stays visible and ranks titles before body matches',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = AppStore(MemoryRepository(), emptyData());
      final library = objects(
        s.current,
        'tools',
      ).firstWhere((tool) => tool['libraryRole'] == '灵感库');
      Json note(String title, String body) => {
        'id': uid(),
        'title': title,
        'body': body,
        'tags': '',
        'category': '线索',
        'links': <String>[],
        'updated': now(),
      };
      objects(library, 'entries').addAll([
        note('灯塔', '标题匹配'),
        note('码头笔记', '远处有一座灯塔。'),
        for (var i = 0; i < 70; i++) note('资料 $i', '正文'),
      ]);
      await tester.pumpWidget(StoryApp(store: s));
      await tester.pumpAndSettle();
      await tester.tap(find.text('灵感库').first);
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, '搜索标题、正文或标签');
      final searchCenter = tester.getCenter(search);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.getCenter(search), searchCenter);
      await tester.enterText(search, '灯塔');
      await tester.pumpAndSettle();
      final titleMatch = find.widgetWithText(ListTile, '灯塔');
      final bodyMatch = find.widgetWithText(ListTile, '码头笔记');
      expect(
        tester.getCenter(titleMatch).dy,
        lessThan(tester.getCenter(bodyMatch).dy),
      );
      expect(find.textContaining('个人资料 · 线索'), findsNWidgets(2));
      await tester.enterText(search, '未收录关键词');
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(find.text('共 72 条'), findsOneWidget);
    },
  );

  testWidgets('knowledge writes multiline text and searches body', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppStore(MemoryRepository(), emptyData());
    seed(s.current);
    await tester.pumpWidget(StoryApp(store: s));
    await tester.pumpAndSettle();
    Future<void> waitForCatalog(String count) async {
      final expected = find.textContaining('内置 $count 条');
      for (var i = 0; i < 100 && expected.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      expect(expected, findsOneWidget);
    }

    await tester.tap(find.text('知识库').first);
    await waitForCatalog('1981');
    await tester.pumpAndSettle();
    final counter = tester.widget<Text>(find.textContaining('条 · 内置'));
    final count = int.parse(
      RegExp(r'内置 (\d+) 条').firstMatch(counter.data!)!.group(1)!,
    );
    expect(count, greaterThanOrEqualTo(1000));
    await tester.tap(find.text('人体与动物世界纪录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧版 · 世界之最与统计').last);
    await waitForCatalog('1210');
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧版 · 世界之最与统计'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧版 · 人体与动物资料').last);
    await waitForCatalog('1326');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '搜索标题、正文或标签'),
      '按体重最大的动物：蓝鲸',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '按体重最大的动物：蓝鲸'));
    await tester.pumpAndSettle();
    expect(find.textContaining('largest-mammal'), findsOneWidget);
    await tester.tap(find.text('复制为可编辑资料'));
    await tester.pumpAndSettle();
    expect(find.textContaining('largest-mammal'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('按体重最大的动物：蓝鲸'), findsOneWidget);
    expect(find.textContaining('个人资料 ·'), findsWidgets);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧版 · 人体与动物资料'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('人体与动物世界纪录').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '搜索标题、正文或标签'),
      '波琳·穆斯特斯',
    );
    await tester.pumpAndSettle();
    expect(find.text('经认证历史最矮女性：波琳·穆斯特斯'), findsOneWidget);
    expect(find.text('导入资料'), findsOneWidget);
    expect(find.text('新建资料'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '经认证历史最矮女性：波琳·穆斯特斯'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制为可编辑资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '标题 *'), '新的资料');
    await tester.enterText(
      find.widgetWithText(TextField, '正文'),
      '中文第一行\n独特关键词',
    );
    final linkButton = find.text('选择关联 · 已选 0 项');
    await tester.ensureVisible(linkButton);
    await tester.tap(linkButton);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索人物或节点'), '林舟');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, '林舟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '搜索标题、正文或标签'),
      '独特关键词',
    );
    await tester.pumpAndSettle();
    expect(find.text('新的资料'), findsOneWidget);
    expect(find.text('雾港与旧灯塔'), findsNothing);
    await tester.tap(find.text('我的资料'));
    await tester.pumpAndSettle();
    expect(find.text('新的资料'), findsOneWidget);
    await s.save();
    final reloaded = await AppStore.load(s.repository);
    expect(
      objects(objects(reloaded.current, 'tools')[1], 'entries').last['body'],
      '中文第一行\n独特关键词',
    );
    expect(
      objects(objects(reloaded.current, 'tools')[1], 'entries').last['links'],
      [objects(reloaded.current, 'people').first['id']],
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
