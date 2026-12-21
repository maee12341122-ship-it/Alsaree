import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/realtime/shop_realtime_provider.dart';
import '../../core/utils/formatters.dart';

final productsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, shopId) async {
  final client = ref.watch(supabaseProvider);
  final products = await client.from('products').select().eq('shop_id', shopId).eq('is_archived', false).order('name');
  final balances = await client.from('inventory_balances').select('product_id,on_hand,damaged_qty,inspection_qty,low_stock_threshold').eq('shop_id', shopId);
  final byId = {for (final row in balances) row['product_id'] as String: row};
  return products.map((row) {
    final item = Map<String, dynamic>.from(row);
    item['balance'] = byId[item['id']] ?? <String, dynamic>{};
    return item;
  }).toList();
});

class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shop = ref.watch(activeShopProvider);
    return shop.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _ErrorPanel(message: error.toString()),
      data: (shopData) {
        final shopId = shopData['id'] as String;
        ref.listen(shopRealtimeProvider(shopId), (_, __) => ref.invalidate(productsProvider(shopId)));
        final products = ref.watch(productsProvider(shopId));
        return Scaffold(
          appBar: AppBar(
            title: const Text('المنتجات'),
            actions: [
              IconButton(tooltip: 'تحديث', onPressed: () => ref.invalidate(productsProvider(shopId)), icon: const Icon(Icons.refresh)),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _showAddProduct(context, ref, shopId),
            icon: const Icon(Icons.add),
            label: const Text('إضافة منتج'),
          ),
          body: products.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => _ErrorPanel(message: error.toString()),
            data: (rows) => rows.isEmpty
                ? const Center(child: Text('لا توجد منتجات بعد. أضف أول منتج للمحل.'))
                : RefreshIndicator(
                    onRefresh: () async => ref.invalidate(productsProvider(shopId)),
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final product = rows[index];
                        final balance = product['balance'] as Map<String, dynamic>;
                        final qty = (balance['on_hand'] as num?)?.toInt() ?? 0;
                        final low = (balance['low_stock_threshold'] as num?)?.toInt() ?? (product['low_stock_threshold'] as num?)?.toInt() ?? 0;
                        final color = qty <= 0 ? Colors.red : (qty <= low ? Colors.orange : Colors.green);
                        return Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                              child: const Icon(Icons.inventory_2_outlined),
                            ),
                            title: Text('${product['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text('${money((product['sale_price_yer'] as num?)?.toDouble() ?? 0)}  •  ${product['sku'] ?? 'بدون رقم'}'),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('$qty قطعة', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                                const Text('المخزون', style: TextStyle(fontSize: 11)),
                              ],
                            ),
                            onTap: () => _showEditProduct(context, ref, shopId, product),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }

  Future<void> _showAddProduct(BuildContext context, WidgetRef ref, String shopId) async {
    var canSetCost = false;
    try {
      canSetCost = await ref.read(supabaseProvider).rpc('can_shop', params: {
        'p_shop_id': shopId,
        'p_permission': 'products.cost_edit',
      }) as bool;
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر التحقق من صلاحية التكلفة: $error')));
      return;
    }
    final name = TextEditingController();
    final price = TextEditingController();
    final cost = TextEditingController();
    final qty = TextEditingController(text: '0');
    final barcode = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final productRequestKey = _uuidV4();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة منتج'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(children: [
                  _field(name, 'اسم المنتج'),
                  _field(price, 'سعر البيع بالريال اليمني', numeric: true),
                  if (canSetCost) _field(cost, 'سعر التكلفة بالريال اليمني', numeric: true),
                  if (canSetCost) _field(qty, 'الكمية الابتدائية', numeric: true),
                  if (!canSetCost) const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('تستطيع إضافة المنتج دون تكلفة أو رصيد افتتاحي. إدخال التكلفة والرصيد يحتاج صلاحية المالك.', style: TextStyle(fontSize: 12))),
                  _field(barcode, 'الباركود (اختياري)', required: false),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                try {
                  final client = ref.read(supabaseProvider);
                  await client.rpc('create_product', params: {
                    'p_shop_id': shopId,
                    'p_name': name.text.trim(),
                    'p_sale_price_yer': price.text.trim(),
                    'p_cost_yer': canSetCost ? cost.text.trim() : '0',
                    'p_opening_qty': canSetCost ? int.parse(qty.text) : 0,
                    'p_barcode': barcode.text.trim().isEmpty ? null : barcode.text.trim(),
                    'p_low_stock_threshold': 0,
                    'p_idempotency_key': productRequestKey,
                  });
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (error) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر حفظ المنتج: $error')));
                  }
                }
              },
              child: const Text('حفظ المنتج'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) ref.invalidate(productsProvider(shopId));
  }

  Future<void> _showEditProduct(BuildContext context, WidgetRef ref, String shopId, Map<String, dynamic> product) async {
    final name = TextEditingController(text: '${product['name']}');
    final price = TextEditingController(text: '${product['sale_price_yer']}');
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل المنتج'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            _field(name, 'اسم المنتج'),
            _field(price, 'سعر البيع بالريال اليمني', numeric: true),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                try {
                  await ref.read(supabaseProvider).from('products').update({
                    'name': name.text.trim(),
                    'sale_price_yer': num.parse(price.text),
                  }).eq('id', product['id']).eq('shop_id', shopId);
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (error) {
                  if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('$error')));
                }
              },
              child: const Text('حفظ التعديلات'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) ref.invalidate(productsProvider(shopId));
  }

  Widget _field(TextEditingController controller, String label, {bool numeric = false, bool required = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          controller: controller,
          keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          validator: (value) {
            if (required && (value == null || value.trim().isEmpty)) return 'هذا الحقل مطلوب';
            if (numeric && value != null && value.trim().isNotEmpty && num.tryParse(value) == null) return 'أدخل رقماً صحيحاً';
            return null;
          },
          decoration: InputDecoration(labelText: label),
        ),
      );

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(message, textAlign: TextAlign.center)));
}
