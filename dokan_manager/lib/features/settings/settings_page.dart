import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';

final exchangeRateProvider = FutureProvider.autoDispose.family<Map<String, dynamic>?, String>((ref, shopId) async {
  return ref.watch(supabaseProvider)
      .from('app_settings')
      .select('exchange_rate_yer_per_usd,updated_at')
      .eq('shop_id', shopId)
      .maybeSingle();
});

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shop = ref.watch(activeShopProvider);
    final user = ref.watch(currentUserProvider);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          shop.when(
            loading: () => const LinearProgressIndicator(),
            error: (error, _) => ListTile(title: const Text('بيانات المحل'), subtitle: Text('$error')),
            data: (data) => Column(children: [
              Card(child: ListTile(leading: const Icon(Icons.store), title: Text('${data['name']}'), subtitle: Text('المنطقة الزمنية: ${data['timezone']} • العملة الأساسية: ${data['base_currency']}'))),
              _ExchangeRateCard(shopId: data['id'] as String),
            ]),
          ),
          user.when(
            loading: () => const SizedBox.shrink(),
            error: (error, _) => const SizedBox.shrink(),
            data: (account) => Card(child: ListTile(leading: const Icon(Icons.person_outline), title: const Text('الحساب الحالي'), subtitle: Text(account?.email ?? 'غير معروف'))),
          ),
          const SizedBox(height: 12),
          Card(child: Column(children: const [
            ListTile(leading: Icon(Icons.people_outline), title: Text('المستخدمون والصلاحيات'), subtitle: Text('تتم إدارة الأدوار والسياسات من قاعدة البيانات حالياً.')),
            Divider(height: 1),
            ListTile(leading: Icon(Icons.currency_exchange), title: Text('العملات'), subtitle: Text('الريال اليمني هو العملة الأساسية، ويُحفظ سعر الصرف المستخدم مع كل عملية مالية.')), 
            Divider(height: 1),
            ListTile(leading: Icon(Icons.print_outlined), title: Text('الفواتير والطباعة'), subtitle: Text('مكتبات PDF والطباعة مضافة للمشروع، وتحتاج إعداد خط عربي وطابعة فعلية.')),
            Divider(height: 1),
            ListTile(leading: Icon(Icons.cloud_sync_outlined), title: Text('المزامنة'), subtitle: Text('عمليات البيع النهائية تعتمد قبول قاعدة البيانات. وضع العمل دون إنترنت يحتاج استكمال تخزين محلي واختبار تعارضات.')),
          ])),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  icon: const Icon(Icons.logout_rounded),
                  title: const Text('تأكيد تسجيل الخروج'),
                  content: const Text('هل تريد تسجيل الخروج من حسابك؟ ستحتاج إلى تسجيل الدخول مرة أخرى للوصول إلى بيانات المحل.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
                    FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('تسجيل الخروج')),
                  ],
                ),
              );
              if (confirmed != true || !context.mounted) return;
              try {
                await ref.read(supabaseProvider).auth.signOut();
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('تعذر تسجيل الخروج: $error')),
                  );
                }
              }
            },
            icon: const Icon(Icons.logout),
            label: const Text('تسجيل الخروج'),
          ),
        ]),
      ),
    );
  }
}


class _ExchangeRateCard extends ConsumerWidget {
  const _ExchangeRateCard({required this.shopId});
  final String shopId;

  Future<void> _editRate(BuildContext context, WidgetRef ref, Map<String, dynamic>? current) async {
    final controller = TextEditingController(text: '${current?['exchange_rate_yer_per_usd'] ?? ''}');
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تحديد سعر الدولار'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'عدد الريالات اليمنية لكل دولار'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final parsed = num.tryParse(controller.text.trim());
                if (parsed != null && parsed > 0) Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null) return;
    try {
      final client = ref.read(supabaseProvider);
      await client.from('app_settings').update({
        'exchange_rate_yer_per_usd': value,
        'updated_by': client.auth.currentUser?.id,
      }).eq('shop_id', shopId);
      ref.invalidate(exchangeRateProvider(shopId));
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ سعر الصرف')));
    } catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('لم يتم حفظ سعر الصرف: $error')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(exchangeRateProvider(shopId));
    return Card(
      child: rate.when(
        loading: () => const ListTile(leading: Icon(Icons.currency_exchange), title: Text('سعر صرف الدولار'), trailing: CircularProgressIndicator()),
        error: (error, _) => ListTile(leading: const Icon(Icons.currency_exchange), title: const Text('سعر صرف الدولار'), subtitle: Text('$error')),
        data: (settings) {
          final current = settings?['exchange_rate_yer_per_usd'];
          return ListTile(
            leading: const Icon(Icons.currency_exchange),
            title: const Text('سعر الصرف المعتمد'),
            subtitle: Text(current == null ? 'غير محدد — لا يمكن اعتماد مبيعات بالدولار' : '1 USD = $current YER'),
            trailing: IconButton(tooltip: 'تعديل سعر الصرف', onPressed: () => _editRate(context, ref, settings), icon: const Icon(Icons.edit_outlined)),
          );
        },
      ),
    );
  }
}
