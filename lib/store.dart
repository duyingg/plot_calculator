import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

abstract class Repository {
  Future<String?> read();
  Future<void> write(String data);
}

class _PreferenceSlot implements Repository {
  final SharedPreferencesAsync prefs;
  final String key;
  _PreferenceSlot(this.prefs, this.key);
  @override
  Future<String?> read() => prefs.getString(key);
  @override
  Future<void> write(String data) => prefs.setString(key, data);
}

class RecoveryRepository implements Repository {
  final Repository primary, previous, damaged;
  String? _confirmed;

  RecoveryRepository(this.primary, this.previous, this.damaged);

  @override
  Future<String?> read() => primary.read();

  @override
  Future<void> write(String data) async {
    final confirmed = _confirmed;
    if (confirmed != null && confirmed != data) {
      await previous.write(confirmed);
    }
    await primary.write(data);
    _confirmed = data;
    if (confirmed == null) await _seedPrevious(data);
  }

  Future<void> _seedPrevious(String raw) async {
    try {
      if (await previous.read() == null) await previous.write(raw);
    } catch (_) {
      // A committed primary remains usable even if the initial copy fails.
    }
  }
}

class LocalRepository extends RecoveryRepository {
  LocalRepository() : this._(SharedPreferencesAsync());

  LocalRepository._(SharedPreferencesAsync prefs)
    : super(
        _PreferenceSlot(prefs, 'story_atelier_v1'),
        _PreferenceSlot(prefs, 'story_atelier_previous_v1'),
        _PreferenceSlot(prefs, 'story_atelier_damaged_v1'),
      );
}

Json _readLocalSnapshot(String raw) {
  try {
    final data = jsonDecode(raw) as Json;
    validateBackup(data);
    if (!objects(data, 'projects').any((p) => p['id'] == data['active'])) {
      throw const FormatException('当前项目引用无效');
    }
    return data;
  } on TypeError {
    throw const FormatException('本机存档格式无效');
  } on FormatException catch (e) {
    throw FormatException(e.message);
  }
}

Future<Json> _decodeSnapshot(Repository repository, String raw) async =>
    repository is LocalRepository
    ? compute(_readLocalSnapshot, raw)
    : _readLocalSnapshot(raw);

class AppStore extends ChangeNotifier {
  final Repository repository;
  Json data;
  String status = '已保存';
  bool dirty = false;
  bool busy = false;
  String? _lastSaved, _pendingSnapshot, _writingSnapshot;
  Future<bool>? _saveFuture;
  AppStore(this.repository, this.data, {String? persisted})
    : _lastSaved = persisted;
  Json get settings => data['settings'];
  List<Json> get projects => objects(data, 'projects');
  Json get current => projects.firstWhere((p) => p['id'] == data['active']);
  static Future<AppStore> load(Repository r) async {
    final raw = await r.read();
    if (raw == null) {
      if (r is RecoveryRepository && await r.previous.read() != null) {
        throw const FormatException('主存档缺失');
      }
      return AppStore(r, emptyData());
    }
    return _openSnapshot(r, raw, await _decodeSnapshot(r, raw));
  }

  static Future<int?> recoveryProjectCount(RecoveryRepository r) async {
    final raw = await r.previous.read();
    if (raw == null) return null;
    return objects(await _decodeSnapshot(r, raw), 'projects').length;
  }

  static Future<AppStore> recover(RecoveryRepository r) async {
    final current = await r.read();
    if (current != null) {
      Json? valid;
      try {
        valid = await _decodeSnapshot(r, current);
      } on FormatException {
        // Only a malformed snapshot can be replaced by the recovery copy.
      }
      if (valid != null) return _openSnapshot(r, current, valid);
    }
    final raw = await r.previous.read();
    if (raw == null) throw const FormatException('没有可恢复的副本');
    final data = await _decodeSnapshot(r, raw);
    if (current != null) await r.damaged.write(current);
    await r.primary.write(raw);
    return _openSnapshot(r, raw, data);
  }

  static Future<AppStore> _openSnapshot(
    Repository r,
    String raw,
    Json data,
  ) async {
    if (r is RecoveryRepository) {
      r._confirmed = raw;
      await r._seedPrevious(raw);
    }
    final store = AppStore(r, data, persisted: jsonEncode(data));
    var updated = store.settings['autoSave'] != true;
    store.settings['autoSave'] = true;
    for (final p in store.projects) {
      updated = installHome(p) || updated;
      updated = migrateRelations(p) || updated;
    }
    if (updated) await store.save();
    return store;
  }

  void changed() {
    current['updated'] = now();
    dirty = true;
    status = '待保存';
    notifyListeners();
    unawaited(save());
  }

  /// One active write and one replaceable pending snapshot, shared by all waiters.
  Future<bool> save() {
    if (busy) return Future.value(false);
    final snapshot = jsonEncode(data);
    if (_saveFuture != null) {
      _pendingSnapshot = snapshot == _writingSnapshot ? null : snapshot;
      return _saveFuture!;
    }
    if (snapshot == _lastSaved) {
      final changed = dirty || status != '已保存';
      dirty = false;
      status = '已保存';
      if (changed) notifyListeners();
      return Future.value(true);
    }
    _pendingSnapshot = snapshot;
    final completion = Completer<bool>();
    _saveFuture = completion.future;
    status = '保存中';
    notifyListeners();
    unawaited(_drain(completion));
    return completion.future;
  }

  Future<void> _drain(Completer<bool> completion) async {
    var ok = true;
    try {
      while (_pendingSnapshot != null) {
        final snapshot = _pendingSnapshot!;
        _pendingSnapshot = null;
        _writingSnapshot = snapshot;
        await repository.write(snapshot);
        _lastSaved = snapshot;
      }
      dirty = jsonEncode(data) != _lastSaved;
      status = dirty ? '待保存' : '已保存';
    } catch (_) {
      ok = false;
      _pendingSnapshot = null;
      dirty = true;
      status = '自动保存失败';
    } finally {
      _writingSnapshot = null;
      _saveFuture = null;
      notifyListeners();
      completion.complete(ok);
    }
  }

  Future<bool> importProjects(List<Json> imported, {Json? settings}) async {
    if (busy || imported.isEmpty) return false;
    busy = true;
    notifyListeners();
    try {
      await _saveFuture;
      final candidate = clone<Json>(data);
      final copies = clone<List>(imported).cast<Json>();
      for (final p in copies) {
        installHome(p);
        migrateRelations(p);
      }
      objects(candidate, 'projects').addAll(copies);
      candidate['active'] = copies.first['id'];
      if (settings != null) candidate['settings'] = clone<Json>(settings);
      candidate['settings']['autoSave'] = true;
      final snapshot = jsonEncode(candidate);
      await repository.write(snapshot);
      data = candidate;
      _lastSaved = snapshot;
      dirty = false;
      status = '已保存';
      return true;
    } catch (_) {
      status = '自动保存失败';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
