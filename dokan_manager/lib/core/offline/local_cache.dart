import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Local persistent cache and durable transaction queue.
/// Queue entries are immutable after creation; retries reuse the same UUID.
class LocalCache {
  LocalCache._();
  static final LocalCache instance = LocalCache._();
  static const _shopPrefix = 'dokan_cache_shop_v1_';
  static const _productsPrefix = 'dokan_cache_products_v1_';
  static const _namedPrefix = 'dokan_cache_named_v1_';
  static const _outboxKey = 'dokan_financial_outbox_v1';
  static Future<void> _writeLock = Future.value();

  Future<T> _serialized<T>(Future<T> Function() action) async {
    final previous = _writeLock;
    final done = Completer<void>();
    _writeLock = done.future;
    await previous;
    try { return await action(); } finally { done.complete(); }
  }

  Future<void> saveShop(String userId, Map<String, dynamic> shop) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_shopPrefix$userId', jsonEncode(shop));
  }

  Future<Map<String, dynamic>?> readShop(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_shopPrefix$userId');
    if (raw == null) return null;
    try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); }
    catch (_) { await prefs.remove('$_shopPrefix$userId'); return null; }
  }

  Future<void> saveProducts(String shopId, List<Map<String, dynamic>> rows) async {
    final prefs = await SharedPreferences.getInstance();
    final safeRows = rows.map((row) => Map<String, dynamic>.from(row)..remove('image_url')).toList();
    await prefs.setString('$_productsPrefix$shopId', jsonEncode(safeRows));
  }

  Future<List<Map<String, dynamic>>?> readProducts(String shopId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_productsPrefix$shopId');
    if (raw == null) return null;
    try { return (jsonDecode(raw) as List).map((row) => Map<String, dynamic>.from(row as Map)).toList(); }
    catch (_) { await prefs.remove('$_productsPrefix$shopId'); return null; }
  }

  Future<void> saveNamed(String shopId, String name, Object? value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_namedPrefix${shopId}_$name', jsonEncode(value));
  }

  Future<dynamic> readNamed(String shopId, String name) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_namedPrefix${shopId}_$name');
    if (raw == null) return null;
    try { return jsonDecode(raw); } catch (_) { return null; }
  }

  Future<List<Map<String, dynamic>>> outbox() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_outboxKey);
    if (raw == null) return [];
    try { return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList(); }
    catch (_) { return []; }
  }

  Future<void> enqueue(Map<String, dynamic> entry) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await outbox();
    if (rows.any((e) => e['id'] == entry['id'])) return;
    rows.add(Map<String, dynamic>.from(entry));
    await prefs.setString(_outboxKey, jsonEncode(rows));
  });

  Future<void> updateOutbox(String id, Map<String, dynamic> changes) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await outbox();
    final index = rows.indexWhere((e) => e['id'] == id);
    if (index < 0) return;
    rows[index].addAll(changes);
    await prefs.setString(_outboxKey, jsonEncode(rows));
  });

  Future<void> removeOutbox(String id) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await outbox();
    rows.removeWhere((e) => e['id'] == id);
    await prefs.setString(_outboxKey, jsonEncode(rows));
  });

  Future<int> pendingCount(String shopId) async => (await outbox()).where((e) => e['shop_id'] == shopId && e['status'] == 'pending').length;
}
