import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final supabaseProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);

final currentUserProvider = StreamProvider<User?>((ref) async* {
  final client = ref.watch(supabaseProvider);
  yield client.auth.currentUser;
  await for (final state in client.auth.onAuthStateChange) {
    yield state.session?.user;
  }
});

final activeShopProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final client = ref.watch(supabaseProvider);
  final user = client.auth.currentUser;
  if (user == null) throw AuthException('يجب تسجيل الدخول أولاً');
  final rows = await client
      .from('shop_members')
      .select('shop_id, shops!inner(id, name, base_currency, timezone)')
      .eq('user_id', user.id)
      .eq('is_active', true)
      .limit(1);
  if (rows.isEmpty) {
    throw StateError('هذا الحساب غير مرتبط بمحل. اطلب من المالك إنشاء المحل أو إضافتك إليه.');
  }
  return Map<String, dynamic>.from(rows.first['shops'] as Map);
});
