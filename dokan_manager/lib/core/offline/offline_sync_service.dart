import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_cache.dart';

/// Replays locally committed sales, purchase receipts and cash movements.
class OfflineSyncService {
  OfflineSyncService._();

  static final OfflineSyncService instance = OfflineSyncService._();

  StreamSubscription<List<ConnectivityResult>>? _subscription;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _retryTimer;
  SupabaseClient? _client;
  bool _running = false;

  void start(SupabaseClient client) {
    _client = client;

    _authSubscription ??=
        client.auth.onAuthStateChange.listen((_) => unawaited(sync()));

    _retryTimer ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(sync()),
    );

    _subscription ??=
        Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(sync());
      }
    });

    unawaited(sync());
  }

  /// Starts synchronization without making the UI wait for it.
  void syncInBackground() {
    unawaited(sync());
  }

  Future<void> sync() async {
    if (_running) return;

    final client = _client;
    if (client == null || client.auth.currentUser == null) return;

    _running = true;

    try {
      final connectivity = await Connectivity().checkConnectivity();

      if (!connectivity.any((r) => r != ConnectivityResult.none)) {
        return;
      }

      final queue = await LocalCache.instance.outbox();

      for (final item in queue) {
        if (item['status'] != 'pending') continue;

        if (client.auth.currentUser == null) break;

        try {
          final params =
              Map<String, dynamic>.from(item['params'] as Map);

          if (item['type'] == 'sale') {
            await client.rpc('create_sale', params: params);
          } else if (item['type'] == 'purchase') {
            await client.rpc(
              'receive_purchase_with_batch',
              params: params,
            );
          } else if (item['type'] == 'cash_movement') {
            await client.rpc(
              'record_cash_movement',
              params: params,
            );
          } else if (item['type'] == 'return') {
            await client.rpc('process_return', params: params);
          } else if (item['type'] == 'debt_payment') {
            await client.rpc(
              'collect_customer_payment',
              params: params,
            );
          } else if (item['type'] == 'expense_payment') {
            await client.rpc('pay_expense', params: params);
          } else {
            await LocalCache.instance.updateOutbox(
              '${item['id']}',
              {
                'status': 'conflict',
                'last_error': 'نوع عملية غير معروف',
              },
            );
            continue;
          }

          await LocalCache.instance.removeOutbox('${item['id']}');
        } on PostgrestException catch (error) {
          await LocalCache.instance.updateOutbox(
            '${item['id']}',
            {
              'status': 'conflict',
              'last_error': error.message,
              'failed_at': DateTime.now().toIso8601String(),
            },
          );
        } catch (_) {
          // Keep pending if a network interruption occurs.
          break;
        }
      }
    } catch (_) {
      // Offline or not initialized.
    } finally {
      _running = false;
    }
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _authSubscription?.cancel();
    _retryTimer?.cancel();
  }
}
