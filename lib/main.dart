import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'domain.dart';
import 'store.dart';
import 'tools.dart';
import 'graph.dart';
import 'projects.dart';
import 'widgets.dart';

const appVersion = '1.3.8';
const backupLimit = 25 * 1024 * 1024;

({List<Json> projects, Json settings}) decodeBackup(Uint8List bytes) {
  final raw = jsonDecode(utf8.decode(bytes));
  return (projects: remapImport(raw), settings: raw['settings'] as Json);
}

class _AppTextScaler extends TextScaler {
  final TextScaler system;
  final double multiplier;
  const _AppTextScaler(this.system, this.multiplier);

  @override
  double scale(double fontSize) => system.scale(fontSize * multiplier);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _AppTextScaler &&
      other.system == system &&
      other.multiplier == multiplier;

  @override
  int get hashCode => Object.hash(system, multiplier);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Noto Sans CJK SC',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Jieba Chinese dictionary',
    ], await rootBundle.loadString('assets/manuscript_dictionary_LICENSE.txt'));
    yield LicenseEntryWithLineBreaks([
      'DejaVu Sans',
    ], await rootBundle.loadString('assets/fonts/DejaVuSans-LICENSE.txt'));
  });
  runApp(StartupApp(repository: LocalRepository()));
}

class StartupApp extends StatefulWidget {
  final RecoveryRepository repository;
  const StartupApp({super.key, required this.repository});

  @override
  State<StartupApp> createState() => _StartupAppState();
}

class _StartupAppState extends State<StartupApp> {
  late final loading = AppStore.load(widget.repository);
  AppStore? recovered;

  @override
  Widget build(BuildContext context) => FutureBuilder<AppStore>(
    future: loading,
    builder: (context, snapshot) {
      final store = recovered ?? snapshot.data;
      if (store != null) return StoryApp(store: store);
      return MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: appTheme(Brightness.light, false),
        darkTheme: appTheme(Brightness.dark, false),
        debugShowCheckedModeBanner: false,
        home: snapshot.hasError
            ? StartupRecovery(
                repository: widget.repository,
                onOpen: (store) => setState(() => recovered = store),
              )
            : const Scaffold(
                body: SafeArea(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '剧情计算器',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 12),
                        Text('正在打开本机小说…'),
                        SizedBox(height: 18),
                        SizedBox(width: 110, child: LinearProgressIndicator()),
                      ],
                    ),
                  ),
                ),
              ),
      );
    },
  );
}

class StartupRecovery extends StatefulWidget {
  final RecoveryRepository repository;
  final ValueChanged<AppStore> onOpen;

  const StartupRecovery({
    super.key,
    required this.repository,
    required this.onOpen,
  });

  @override
  State<StartupRecovery> createState() => _StartupRecoveryState();
}

class _StartupRecoveryState extends State<StartupRecovery> {
  late final preview = AppStore.recoveryProjectCount(widget.repository);
  bool busy = false;
  String? error;

  Future<void> open({bool recover = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final store = await (recover
          ? AppStore.recover(widget.repository)
          : AppStore.load(widget.repository));
      if (mounted) {
        setState(() => busy = false);
        widget.onOpen(store);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = recover ? '恢复失败，请检查设备存储后重试。' : '仍无法打开主存档。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: FutureBuilder<int?>(
                  future: preview,
                  builder: (context, snapshot) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.storage_outlined, size: 40),
                      const SizedBox(height: 12),
                      Text(
                        '本机存档打不开',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const Text('程序保留了原始数据。可以重试打开，或在有可用副本时恢复。'),
                      if (snapshot.data case final count?) ...[
                        const SizedBox(height: 12),
                        Text('上次可用副本包含 $count 部小说。'),
                        const Text('恢复后，副本生成以来的修改可能需要重新录入。'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  final accepted = await confirm(
                                    context,
                                    '恢复上次副本？',
                                    '原主存档会另存，程序将打开上次可用的副本。',
                                  );
                                  if (accepted && mounted) {
                                    await open(recover: true);
                                  }
                                },
                          child: const Text('恢复上次副本'),
                        ),
                      ],
                      if (snapshot.connectionState == ConnectionState.done &&
                          !snapshot.hasData)
                        const Text('没有可用的本机恢复副本。'),
                      if (busy) const LinearProgressIndicator(),
                      if (error != null)
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      OutlinedButton(
                        onPressed: busy ? null : () => open(),
                        child: const Text('重试打开'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class StoryApp extends StatefulWidget {
  final AppStore store;
  const StoryApp({super.key, required this.store});
  @override
  State<StoryApp> createState() => _StoryAppState();
}

class _StoryAppState extends State<StoryApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(refresh);
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(refresh);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused)) {
      widget.store.save();
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '剧情计算器',
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) {
      final multiplier = switch (widget.store.settings['fontSize']) {
        'small' => .9,
        'large' => 1.1,
        'larger' => 1.2,
        _ => 1.0,
      };
      return AbsorbPointer(
        absorbing: widget.store.busy,
        child: multiplier == 1
            ? child
            : MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: _AppTextScaler(
                    MediaQuery.textScalerOf(context),
                    multiplier,
                  ),
                ),
                child: child!,
              ),
      );
    },
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light, widget.store.settings['dense']),
    darkTheme: appTheme(Brightness.dark, widget.store.settings['dense']),
    themeMode:
        {
          'light': ThemeMode.light,
          'dark': ThemeMode.dark,
        }[widget.store.settings['theme']] ??
        ThemeMode.system,
    home: Atelier(store: widget.store),
  );
}

class Atelier extends StatefulWidget {
  final AppStore store;
  const Atelier({super.key, required this.store});
  @override
  State<Atelier> createState() => _AtelierState();
}

class _AtelierState extends State<Atelier> {
  int tab = 0;
  int targetSequence = 0;
  ({String projectId, String nodeId, int tab, int sequence})? graphTarget;
  final homeKey = GlobalKey<HomePageState>();
  bool homeEditing = false;
  String? backupOperation;
  final visited = <String, Set<int>>{};
  AppStore get s => widget.store;
  Json get p => s.current;
  Set<int> get opened => visited.putIfAbsent(p['id'], () => {tab});

  void locateFromEntry(String id) {
    final destination = objects(p, 'people').any((n) => n['id'] == id) ? 2 : 1;
    final key = destination == 2 ? 'people' : 'plotNodes';
    if (!objects(p, key).any((n) => n['id'] == id)) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      tab = destination;
      opened.add(tab);
      graphTarget = (
        projectId: p['id'] as String,
        nodeId: id,
        tab: destination,
        sequence: ++targetSequence,
      );
    });
  }

  (String, int)? targetFor(int destination) {
    final target = graphTarget;
    if (target == null ||
        target.projectId != p['id'] ||
        target.tab != destination) {
      return null;
    }
    return (target.nodeId, target.sequence);
  }

  Future<void> projects() async {
    final previous = p['id'];
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ProjectLibrary(store: s)));
    if (mounted && previous != p['id']) endHomeEditing();
  }

  void endHomeEditing() {
    if (graphTarget != null) setState(() => graphTarget = null);
    if (homeEditing) homeKey.currentState?.layout();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: tab == 0 && !homeEditing && !s.dirty,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop) return;
      if (tab != 0) {
        setState(() => tab = 0);
      } else if (homeEditing) {
        homeKey.currentState?.layout();
      } else if (s.dirty) {
        await s.save();
        if (context.mounted && s.dirty) message(context, s.status);
      }
    },
    child: Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 20,
        backgroundColor: Colors.transparent,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tab != 1)
              Flexible(
                child: tab == 0 && !homeEditing
                    ? InkWell(
                        onTap: projects,
                        borderRadius: BorderRadius.circular(8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '我的创作工具',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              p['name'],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      )
                    : Text(
                        [
                          homeEditing ? '编辑布局' : '我的创作工具',
                          '剧情网',
                          '关系网',
                          '设置',
                        ][tab],
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            if (tab == 1) ...[
              SegmentedButton<String>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(32, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                selected: {p['plotView']['mode'] ?? s.settings['defaultMode']},
                onSelectionChanged: (types) {
                  p['plotView']['mode'] = types.single;
                  s.changed();
                },
                segments: [
                  for (final type in plotTypes)
                    ButtonSegment(
                      value: type,
                      tooltip: type,
                      label: Text(type[0]),
                    ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          if (tab == 0)
            IconButton(
              tooltip: homeEditing ? '完成布局' : '编辑布局',
              onPressed: () => homeKey.currentState?.layout(),
              icon: Icon(
                homeEditing ? Icons.check : Icons.edit_outlined,
                size: 22,
              ),
            ),
          if (s.status.contains('失败'))
            IconButton(
              tooltip: '自动保存失败，点此重试',
              onPressed: () async {
                final ok = await s.save();
                if (context.mounted) message(context, ok ? '已保存到本机' : s.status);
              },
              icon: const Icon(Icons.error_outline, size: 18),
            ),
          if (tab != 0)
            IconButton(
              tooltip: '切换小说',
              onPressed: projects,
              icon: const Icon(Icons.swap_horiz),
            )
          else if (!(tab == 0 && homeEditing))
            PopupMenuButton<String>(
              tooltip: '更多',
              icon: const Icon(Icons.more_horiz),
              onSelected: (action) {
                if (action == 'projects') projects();
                if (action == 'tools') homeKey.currentState?.allTools();
                if (action == 'create') homeKey.currentState?.create();
              },
              itemBuilder: (_) => [
                if (tab == 0)
                  const PopupMenuItem(value: 'create', child: Text('新建工具')),
                if (tab == 0)
                  const PopupMenuItem(value: 'tools', child: Text('全部工具')),
                const PopupMenuItem(value: 'projects', child: Text('项目管理')),
              ],
            ),
          const SizedBox(width: 12),
        ],
      ),
      body: IndexedStack(
        index: tab,
        children: [
          HomePage(
            key: homeKey,
            store: s,
            onLayoutChanged: (editing) => setState(() => homeEditing = editing),
            onLocate: locateFromEntry,
          ),
          if (opened.contains(1))
            GraphPage(
              key: ValueKey('plot${p['id']}'),
              store: s,
              relation: false,
              target: targetFor(1),
            )
          else
            const SizedBox(),
          if (opened.contains(2))
            GraphPage(
              key: ValueKey('rel${p['id']}'),
              store: s,
              relation: true,
              target: targetFor(2),
            )
          else
            const SizedBox(),
          settingsPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: leftHanded(s.settings) ? 3 - tab : tab,
        onDestinationSelected: (v) {
          final destination = leftHanded(s.settings) ? 3 - v : v;
          setState(() {
            opened.add(destination);
            tab = destination;
          });
        },
        destinations: leftHanded(s.settings)
            ? destinations.reversed.toList()
            : destinations,
      ),
    ),
  );
  static const destinations = [
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home),
      label: '首页',
    ),
    NavigationDestination(
      icon: Icon(Icons.account_tree_outlined),
      label: '剧情网',
    ),
    NavigationDestination(icon: Icon(Icons.people_outline), label: '关系网'),
    NavigationDestination(icon: Icon(Icons.tune), label: '设置'),
  ];
  Widget settingsPage() => DropdownButtonHideUnderline(
    child: ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        section('外观偏好'),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('主题模式'),
                trailing: DropdownButton<String>(
                  value: s.settings['theme'],
                  items: const [
                    DropdownMenuItem(value: 'system', child: Text('跟随系统')),
                    DropdownMenuItem(value: 'light', child: Text('浅色')),
                    DropdownMenuItem(value: 'dark', child: Text('深色')),
                  ],
                  onChanged: (v) {
                    s.settings['theme'] = v;
                    s.changed();
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('紧凑界面'),

                value: s.settings['dense'],
                onChanged: (v) {
                  s.settings['dense'] = v;
                  s.changed();
                },
              ),
              ListTile(
                title: const Text('字号'),
                trailing: DropdownButton<String>(
                  value: s.settings['fontSize'] ?? 'normal',
                  items: [
                    for (final size in fontSizes.entries)
                      DropdownMenuItem(
                        value: size.key,
                        child: Text(size.value),
                      ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    s.settings['fontSize'] = v;
                    s.changed();
                  },
                ),
              ),
            ],
          ),
        ),
        section('功能与支持'),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('使用帮助'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openSettingsItem('使用帮助', const [
                  ListTile(
                    title: Text('首页与工具'),
                    subtitle: Text('打开知识库、灵感库或计算工具。点首页编辑按钮后可拖动工具、移入文件夹，或删除工具。'),
                  ),
                  ListTile(
                    title: Text('剧情网'),
                    subtitle: Text(
                      '用标题旁的主／暗／伏切换线路。其他线路的节点先点选，选中后可拖动，再点一次切换线路并编辑。搜索可按事件、章节或正文定位，并切换到节点所在的线路。',
                    ),
                  ),
                  ListTile(
                    title: Text('关系网'),
                    subtitle: Text(
                      '直接相连的角色沿一圈排列。点角色切换聚焦，点连线编辑关系名称。放不下的角色可从「更多」查看和编辑关系。新人物会先出现在画布空位，方便立即连线。',
                    ),
                  ),
                  ListTile(
                    title: Text('保存和备份'),
                    subtitle: Text('节点与连线编辑返回时保存。可从设置导出和导入完整备份，导入内容作为新项目。'),
                  ),
                ]),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('关于我们'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openSettingsItem('关于我们', [
                  const ListTile(
                    title: Text('剧情计算器'),
                    subtitle: Text('版本 $appVersion · 本地小说创作工具'),
                  ),
                  ListTile(
                    title: const Text('开源许可'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: '剧情计算器',
                      applicationVersion: appVersion,
                    ),
                  ),
                ]),
              ),
              ListTile(
                leading: const Icon(Icons.feedback_outlined),
                title: const Text('反馈与建议'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const _FeedbackPage(),
                  ),
                ),
              ),
              SwitchListTile(
                title: const Text('实验性功能'),
                value: s.settings['experimentalFeatures'] == true,
                onChanged: (v) {
                  s.settings['experimentalFeatures'] = v;
                  s.changed();
                },
              ),
              if (s.settings['experimentalFeatures'] == true)
                SwitchListTile(
                  title: const Text('左手模式'),
                  value: leftHanded(s.settings),
                  onChanged: (v) {
                    s.settings['leftHanded'] = v;
                    s.changed();
                  },
                ),
            ],
          ),
        ),
        section('本地资料'),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('当前项目数据'),
                subtitle: Text(
                  '${objects(p, 'tools').length} 个工具 · ${objects(p, 'plotNodes').length} 个剧情节点\n${objects(p, 'people').length} 位人物 · ${objects(p, 'relations').length} 条关系',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.upload_file),
                title: const Text('导出完整备份'),

                trailing: const Icon(Icons.chevron_right),
                onTap: backupOperation == null ? exportBackup : null,
                subtitle: backupOperation == 'export'
                    ? const Text('正在准备备份…')
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('从备份导入'),

                trailing: const Icon(Icons.chevron_right),
                onTap: backupOperation == null ? importBackup : null,
                subtitle: backupOperation == 'import'
                    ? const Text('正在处理备份…')
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.auto_stories_outlined),
                title: const Text('载入示例项目'),

                onTap: () {
                  final example = project('示例');
                  seed(example);
                  s.projects.add(example);
                  s.data['active'] = example['id'];
                  s.changed();
                  endHomeEditing();
                  setState(() => tab = 0);
                },
              ),
            ],
          ),
        ),
      ],
    ),
  );
  void openSettingsItem(String title, List<Widget> children) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListView(padding: const EdgeInsets.all(20), children: children),
        ),
      ),
    );
  }

  Future<void> exportBackup() async {
    if (backupOperation != null) return;
    setState(() => backupOperation = 'export');
    try {
      if (!await s.save()) throw const FormatException('本地保存失败，请先重试');
      final bytes = await compute(encodeBackup, s.data);
      if (!mounted) return;
      final path = await FilePicker.saveFile(
        dialogTitle: '导出剧情计算器备份',
        fileName: '剧情计算器-${DateTime.now().millisecondsSinceEpoch}.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );
      if (mounted && path != null) message(context, '备份已导出');
    } catch (_) {
      if (mounted) message(context, '导出失败，请检查存储权限和可用空间后重试');
    } finally {
      if (mounted) setState(() => backupOperation = null);
    }
  }

  Future<void> importBackup() async {
    if (backupOperation != null) return;
    setState(() => backupOperation = 'import');
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null) return;
      final size = result.lengthSync();
      if (size != null && (size == 0 || size > backupLimit)) {
        throw const FormatException('文件为空或超过 25 MB');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in result.readAsByteStream()) {
        if (bytes.length + chunk.length > backupLimit) {
          throw const FormatException('备份超过 25 MB');
        }
        bytes.add(chunk);
      }
      if (bytes.isEmpty) throw const FormatException('备份文件为空');
      final parsed = await compute(decodeBackup, bytes.takeBytes());
      final imported = parsed.projects;
      final counts = imported
          .map(
            (p) =>
                '${p['name']}：${objects(p, 'tools').length} 工具，${objects(p, 'plotNodes').length} 节点，${objects(p, 'people').length} 人物',
          )
          .join('\n');
      if (!mounted) return;
      var restoreSettings = false;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('确认作为新项目导入？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$counts\n\n原项目不覆盖。'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('同时恢复备份中的偏好设置'),
                    value: restoreSettings,
                    onChanged: (v) => update(() => restoreSettings = v!),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('导入'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true) return;
      final ok = await s.importProjects(
        imported,
        settings: restoreSettings ? parsed.settings : null,
      );
      if (mounted) {
        if (ok) {
          endHomeEditing();
          setState(() => tab = 0);
        }
        message(context, ok ? '导入完成' : '写入失败，原项目已保留，请重新导入');
      }
    } on FormatException catch (e) {
      if (mounted) message(context, '无法导入：${e.message}');
    } catch (_) {
      if (mounted) message(context, '文件内容或引用无效，未写入任何项目');
    } finally {
      if (mounted) setState(() => backupOperation = null);
    }
  }
}

class _FeedbackPage extends StatefulWidget {
  const _FeedbackPage();

  @override
  State<_FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<_FeedbackPage> {
  String feedback = '';

  Future<void> copyFeedback() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: '剧情计算器 $appVersion\n\n${feedback.trim()}'),
      );
      if (mounted) message(context, '反馈已复制');
    } catch (_) {
      if (mounted) message(context, '无法访问剪贴板，可长按正文手动复制');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('反馈与建议')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 16),
        TextField(
          decoration: const InputDecoration(labelText: '反馈内容'),
          minLines: 5,
          maxLines: 12,
          onChanged: (value) => setState(() => feedback = value),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: feedback.trim().isEmpty ? null : copyFeedback,
          icon: const Icon(Icons.copy_outlined),
          label: const Text('复制反馈'),
        ),
      ],
    ),
  );
}
