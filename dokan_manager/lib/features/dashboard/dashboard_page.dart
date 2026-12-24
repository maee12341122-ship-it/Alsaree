import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/offline/local_cache.dart';
import '../../core/utils/formatters.dart';
import '../../core/realtime/shop_realtime_provider.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shop = ref.watch(activeShopProvider);
    return shop.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => context.push('/setup'),
                icon: const Icon(Icons.store),
                label: const Text('إنشاء المحل لأول مرة'),
              ),
              TextButton(
                onPressed: () => ref.invalidate(activeShopProvider),
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
        ),
      ),
      data: (shopData) => _DashboardContent(shop: shopData),
    );
  }
}

class _DashboardContent extends ConsumerStatefulWidget {
  const _DashboardContent({required this.shop});
  final Map<String, dynamic> shop;

  @override
  ConsumerState<_DashboardContent> createState() => _DashboardContentState();
}

class _DashboardContentState extends ConsumerState<_DashboardContent> {
  Map<String, dynamic>? _summary;
  bool _loading = true;
  bool _showingCachedData = false;
  String? _error;
  DateTime? _lastUpdated;

  String get _cacheKey => 'dashboard_summary';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shopId = widget.shop['id'] as String;

    if (mounted) {
      setState(() {
        _loading = _summary == null;
        _error = null;
      });
    }

    // Render the last successful dashboard snapshot before waiting for a
    // network request. This avoids a blank dashboard during offline startup.
    try {
      final cached = await LocalCache.instance.readNamed(shopId, _cacheKey);
      if (cached is Map && mounted) {
        setState(() {
          _summary = Map<String, dynamic>.from(cached);
          _showingCachedData = true;
        });
      }
    } catch (_) {
      // A corrupt or missing cache must not prevent online loading.
    }

    try {
      final connectivity = await Connectivity().checkConnectivity();
      if (!connectivity.any((result) => result != ConnectivityResult.none)) {
        if (_summary == null) {
          _error = 'لا توجد بيانات لوحة تحكم محفوظة. اتصل بالإنترنت مرة واحدة لتجهيزها.';
        }
        _showingCachedData = _summary != null;
        return;
      }

      final result = await ref
          .read(supabaseProvider)
          .rpc('dashboard_summary', params: {'p_shop_id': shopId})
          .timeout(const Duration(seconds: 8));

      final summary = Map<String, dynamic>.from(result as Map);
      await LocalCache.instance.saveNamed(shopId, _cacheKey, summary);

      if (mounted) {
        setState(() {
          _summary = summary;
          _showingCachedData = false;
          _error = null;
          _lastUpdated = DateTime.now();
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          if (_summary == null) {
            _error = 'تعذر تحميل ملخص المحل: $error';
          } else {
            _showingCachedData = true;
            _error = 'لا يمكن تحديث البيانات الآن. تعرض آخر نسخة محفوظة محلياً.';
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(shopRealtimeProvider(widget.shop['id'] as String), (_, __) {
      _load();
    });

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.shop['name'] as String? ?? 'لوحة التحكم'),
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث البيانات',
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'ملخص المحل',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                'تقرير اليوم وفق توقيت المحل',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (_showingCachedData) ...[
                const SizedBox(height: 10),
                const Card(
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.cloud_off_outlined),
                    title: Text('وضع العمل دون إنترنت'),
                    subtitle: Text(
                      'هذه آخر بيانات محفوظة على الجهاز. ستُحدّث عند عودة الاتصال.',
                    ),
                  ),
                ),
              ],
              if (_lastUpdated != null && !_showingCachedData)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'آخر تحديث: ${_lastUpdated!.hour.toString().padLeft(2, '0')}:${_lastUpdated!.minute.toString().padLeft(2, '0')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 12),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!),
                  ),
                ),
              if (_summary != null) ...[
                GridView.count(
                  crossAxisCount:
                      MediaQuery.sizeOf(context).width > 700 ? 4 : 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.55,
                  children: [
                    _MetricCard(
                      title: 'مبيعات اليوم',
                      value: money(
                        (_summary!['sales_today_yer'] as num?)
                                ?.toDouble() ??
                            0,
                      ),
                      icon: Icons.trending_up,
                    ),
                    _MetricCard(
                      title: 'مصروفات مدفوعة اليوم',
                      value: money(
                        (_summary!['expenses_paid_today_yer'] as num?)
                                ?.toDouble() ??
                            0,
                      ),
                      icon: Icons.payments_outlined,
                    ),
                    _MetricCard(
                      title: 'فواتير اليوم',
                      value: '${_summary!['invoice_count_today'] ?? 0}',
                      icon: Icons.receipt_long_outlined,
                    ),
                    _MetricCard(
                      title: 'ديون العملاء',
                      value: money(
                        (_summary!['customer_debt_yer'] as num?)
                                ?.toDouble() ??
                            0,
                      ),
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                    _MetricCard(
                      title: 'مخزون منخفض',
                      value: '${_summary!['low_stock_products'] ?? 0}',
                      icon: Icons.warning_amber_outlined,
                    ),
                    _MetricCard(
                      title: 'منتجات نافدة',
                      value: '${_summary!['out_of_stock_products'] ?? 0}',
                      icon: Icons.remove_shopping_cart_outlined,
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              const Text(
                'اختصارات سريعة',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount:
                    MediaQuery.sizeOf(context).width > 700 ? 4 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 2.5,
                children: [
                  _Shortcut(
                    label: 'بيع جديد',
                    icon: Icons.point_of_sale,
                    onTap: () => context.go('/pos'),
                  ),
                  _Shortcut(
                    label: 'إدارة المنتجات',
                    icon: Icons.inventory_2,
                    onTap: () => context.go('/products'),
                  ),
                  _Shortcut(
                    label: 'مسح باركود',
                    icon: Icons.qr_code_scanner,
                    onTap: () => context.push('/scanner'),
                  ),
                  _Shortcut(
                    label: 'إعدادات المحل',
                    icon: Icons.settings,
                    onTap: () => context.go('/settings'),
                  ),
                  _Shortcut(
                    label: 'الفواتير والطباعة',
                    icon: Icons.receipt_long,
                    onTap: () => context.go('/invoices'),
                  ),
                  _Shortcut(
                    label: 'ديون العملاء',
                    icon: Icons.account_balance_wallet,
                    onTap: () => context.go('/debts'),
                  ),
                  _Shortcut(
                    label: 'المصروفات والصرف',
                    icon: Icons.payments,
                    onTap: () => context.go('/expenses'),
                  ),
                  _Shortcut(
                    label: 'المشتريات وإدخال المخزون',
                    icon: Icons.add_shopping_cart,
                    onTap: () => context.go('/purchases'),
                  ),
                  _Shortcut(
                    label: 'التقارير والتحليلات',
                    icon: Icons.query_stats,
                    onTap: () => context.go('/reports'),
                  ),
                  _Shortcut(
                    label: 'الصندوق والمرتجعات',
                    icon: Icons.point_of_sale_outlined,
                    onTap: () => context.go('/operations'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'تنبيه محاسبي: المبيعات والتحصيلات والأرباح والأرصدة النقدية مؤشرات مختلفة. لا تعتبر تحصيل دين سابق مبيعاً جديداً، ولا تعتبر شراء المخزون مصروفاً تشغيلياً فورياً.',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.icon,
  });

  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
