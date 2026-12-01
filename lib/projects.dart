import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'domain.dart';
import 'store.dart';
import 'widgets.dart';

class ProjectLibrary extends StatefulWidget {
  final AppStore store;
  const ProjectLibrary({super.key, required this.store});

  @override
  State<ProjectLibrary> createState() => _ProjectLibraryState();
}

class _ProjectLibraryState extends State<ProjectLibrary> {
  String query = '';
  bool working = false;
  AppStore get s => widget.store;

  void open(Json item) {
    if (item['id'] != s.current['id']) {
      s.data['active'] = item['id'];
      s.changed();
    }
    Navigator.pop(context);
  }

  Future<void> create() async {
    final name = await askText(context, '新建小说');
    if (name == null || !mounted) return;
    final item = project(name);
    installHome(item);
    s.projects.add(item);
    open(item);
  }

  Future<void> edit(Json item, String action) async {
    if (working) return;
    if (action == 'copy') {
      await copy(item);
      return;
    }
    if (action == 'export') {
      await export(item);
      return;
    }
    if (action == 'rename') {
      final name = await askText(context, '重命名小说', item['name']);
      if (name == null || !mounted || item['name'] == name) return;
      item['name'] = name;
      item['updated'] = now();
    } else {
      final accepted = await confirm(
        context,
        '删除小说？',
        '“${item['name']}”的工具、资料、剧情和人物会一并删除。',
      );
      if (!accepted || !mounted) return;
      if (s.projects.length == 1) {
        final replacement = project('我的故事');
        installHome(replacement);
        s.projects.add(replacement);
      }
      s.projects.remove(item);
      if (s.data['active'] == item['id']) {
        s.data['active'] = s.projects.first['id'];
      }
    }
    s.changed();
  }

  Future<void> copy(Json item) async {
    final name = await askText(context, '创建小说副本', '${item['name']}（副本）');
    if (!mounted || name == null) return;
    setState(() => working = true);
    try {
      final duplicate = await compute(duplicateProject, (
        project: item,
        settings: s.settings,
        name: name,
      ));
      if (!mounted) return;
      final saved = await s.importProjects([duplicate]);
      if (!mounted) return;
      if (saved) {
        Navigator.pop(context);
      } else {
        message(context, '副本未写入，原小说已保留');
      }
    } catch (_) {
      if (mounted) message(context, '无法复制此小说');
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> export(Json item) async {
    setState(() => working = true);
    try {
      if (!await s.save()) throw const FormatException('保存失败');
      final bytes = await compute(encodeBackup, {
        'settings': s.settings,
        'projects': [item],
      });
      if (!mounted) return;
      final path = await FilePicker.saveFile(
        dialogTitle: '导出此小说',
        fileName: '小说备份-${DateTime.now().millisecondsSinceEpoch}.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (mounted && path != null) message(context, '已导出「${item['name']}」');
    } catch (_) {
      if (mounted) message(context, '无法导出小说，请检查设备存储后重试');
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('小说项目'),
      actions: [
        IconButton(
          tooltip: '新建小说',
          icon: const Icon(Icons.add),
          onPressed: working ? null : create,
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final current = s.current;
        final items = [current, ...s.projects.where((item) => item != current)]
            .where(
              (item) => (item['name'] as String).toLowerCase().contains(query),
            )
            .toList();
        return Column(
          children: [
            if (working) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: TextField(
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
                decoration: const InputDecoration(
                  labelText: '搜索小说',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const Center(child: Text('没有匹配的小说'))
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final active = item == current;
                        final nodes = objects(item, 'plotNodes').length;
                        final people = objects(item, 'people').length;
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              active
                                  ? Icons.check_circle_outline
                                  : Icons.auto_stories_outlined,
                            ),
                            title: Text(
                              item['name'],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${active ? '当前小说 · ' : ''}$nodes 个剧情节点 · $people 位人物',
                            ),
                            onTap: working ? null : () => open(item),
                            trailing: PopupMenuButton<String>(
                              tooltip: '管理小说',
                              enabled: !working,
                              onSelected: (action) => edit(item, action),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'rename',
                                  child: Text('重命名'),
                                ),
                                PopupMenuItem(
                                  value: 'copy',
                                  child: Text('创建副本'),
                                ),
                                PopupMenuItem(
                                  value: 'export',
                                  child: Text('导出此小说'),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除小说'),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );
}
