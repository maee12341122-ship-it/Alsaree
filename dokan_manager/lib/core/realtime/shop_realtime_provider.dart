import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_providers.dart';

/// Emits whenever a shop-scoped table changes. Consumers invalidate their own
/// repositories and re-read authoritative rows from PostgreSQL.
final shopRealtimeProvider = StreamProvider.autoDispose.family<void, String>((ref, shopId) {
  final client = ref.watch(supabaseProvider);
  final controller = StreamController<void>();
  final filter = PostgresChangeFilter(
    type: PostgresChangeFilterType.eq,
    column: 'shop_id',
    value: shopId,
  );
  final channel = client.channel('shop-$shopId-live')
    ..onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'products',
      filter: filter,
      callback: (_) { if (!controller.isClosed) controller.add(null); },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'inventory_balances',
      filter: filter,
      callback: (_) { if (!controller.isClosed) controller.add(null); },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'sales',
      filter: filter,
      callback: (_) { if (!controller.isClosed) controller.add(null); },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'expenses',
      filter: filter,
      callback: (_) { if (!controller.isClosed) controller.add(null); },
    )
    ..subscribe();

  ref.onDispose(() {
    unawaited(controller.close());
    unawaited(client.removeChannel(channel).then<void>((_) {}));
  });
  return controller.stream;
});
