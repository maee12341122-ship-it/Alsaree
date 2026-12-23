import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persistent, shop-scoped cache used to keep read-only reference data available
/// when the network is temporarily unavailable. Financial writes must still be
/// submitted through server RPCs until the transactional outbox is implemented.
class OfflineCacheService {
  static String _key(String shopId, String collection) =>
      'dokan.cache.$shopId.$collection';

  Future<void> saveRows(
    String shopId,
    String collection,
    List<Map<String, dynamic>> rows,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(shopId, collection), jsonEncode(rows));
    await prefs.setInt('${_key(shopId, collection)}.saved_at', DateTime.now().millisecondsSinceEpoch);
  }

  Future<List<Map<String, dynamic>>?> readRows(
    String shopId,
    String collection,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(shopId, collection));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } on FormatException {
      return null;
    }
  }

  Future<DateTime?> lastSavedAt(String shopId, String collection) async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getInt('${_key(shopId, collection)}.saved_at');
    return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }
}
