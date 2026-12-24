import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../offline/local_cache.dart';

final supabaseProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);

final currentUserProvider = StreamProvider<User?>((ref) async* {
  final client = ref.watch(supabaseProvider);
  yield client.auth.currentUser;
  await for (final state in client.auth.onAuthStateChange) {
    yield state.session?.user;
  }
});

Future<bool> _hasNetworkTransport() async {
  try {
    final results = await Connectivity().checkConnectivity();
    return results.any((result) => result != ConnectivityResult.none);
  } catch (_) {
    // Connectivity detection is advisory only. The actual request below
    // still has a timeout and a cached-data fallback.
    return true;
  }
}

final activeShopProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final client = ref.watch(supabaseProvider);
  final user = client.auth.currentUser;

  // Supabase restores its persisted session during initialize(). We never
  // store the user's password in the local cache.
  if (user == null) {
    throw AuthException(
      'لا توجد جلسة دخول محفوظة. اتصل بالإنترنت وسجّل الدخول مرة واحدة.',
    );
  }

  final cachedShop = await LocalCache.instance.readShop(user.id);

  // Prefer the cached shop immediately when the device has no network.
  if (!await _hasNetworkTransport()) {
    if (cachedShop != null) return cachedShop;
    throw StateError(
      'لا توجد بيانات محل محفوظة على هذا الجهاز. اتصل بالإنترنت وافتح المحل مرة واحدة أولاً.',
    );
  }

  try {
    final rows = await client
        .from('shop_members')
        .select('shop_id, shops!inner(id, name, base_currency, timezone)')
        .eq('user_id', user.id)
        .eq('is_active', true)
        .limit(1)
        .timeout(const Duration(seconds: 8));

    // An online, successful response with no membership should not silently
    // grant access to an old cached shop.
    if (rows.isEmpty) {
      throw StateError(
        'هذا الحساب غير مرتبط بمحل. اطلب من المالك إنشاء المحل أو إضافتك إليه.',
      );
    }

    final shop = Map<String, dynamic>.from(rows.first['shops'] as Map);
    await LocalCache.instance.saveShop(user.id, shop);
    return shop;
  } catch (error) {
    // A network timeout or temporary server error may use a shop previously
    // confirmed for this signed-in user. A successful empty membership result
    // above is deliberately kept as an authorization error.
    if (cachedShop != null && error is! StateError) {
      return cachedShop;
    }
    rethrow;
  }
});
