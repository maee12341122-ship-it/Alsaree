
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/realtime/shop_realtime_provider.dart';
import '../../core/utils/formatters.dart';

final productsProvider =
    FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>(
  (ref, shopId) async {
    final client = ref.watch(supabaseProvider);

    final products = await client
        .from('products')
        .select()
        .eq('shop_id', shopId)
        .eq('is_archived', false)
        .order('name');

    final balances = await client
        .from('inventory_balances')
        .select(
          'product_id,on_hand,damaged_qty,inspection_qty,low_stock_threshold',
        )
        .eq('shop_id', shopId);

    final images = await client
        .from('product_images')
        .select('product_id,storage_path,is_primary')
        .eq('shop_id', shopId)
        .order('is_primary', ascending: false)
        .order('sort_order');

    final barcodes = await client
        .from('product_barcodes')
        .select('product_id,barcode')
        .eq('shop_id', shopId);

    final byId = {
      for (final row in balances) row['product_id'] as String: row,
    };

    final imageById = <String, String>{};

    for (final row in images) {
      final id = row['product_id'] as String;

      if (imageById.containsKey(id)) continue;

      try {
        imageById[id] = await client.storage
            .from('shop-assets')
            .createSignedUrl(row['storage_path'] as String, 3600);
      } catch (_) {
        // A missing or expired image should never block the product list.
      }
    }

    final barcodeById = <String, String>{};

    for (final row in barcodes) {
      barcodeById.putIfAbsent(
        row['product_id'] as String,
        () => row['barcode'] as String,
      );
    }

    return products.map((row) {
      final item = Map<String, dynamic>.from(row);
      item['balance'] = byId[item['id']] ?? <String, dynamic>{};
      item['image_url'] = imageById[item['id']];
      item['barcode'] = barcodeById[item['id']];
      return item;
    }).toList();
  },
);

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

        ref.listen(
          shopRealtimeProvider(shopId),
          (_, __) => ref.invalidate(productsProvider(shopId)),
        );

        final products = ref.watch(productsProvider(shopId));

        return Scaffold(
          appBar: AppBar(
            title: const Text('المنتجات'),
            actions: [
              IconButton(
                tooltip: 'تحديث',
                onPressed: () => ref.invalidate(productsProvider(shopId)),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _showProductEditor(context, ref, shopId),
            icon: const Icon(Icons.add),
            label: const Text('إضافة منتج'),
          ),
          body: products.when(
            loading: () => const Center(
              child: CircularProgressIndicator(),
            ),
            error: (error, _) => _ErrorPanel(message: error.toString()),
            data: (rows) {
              if (rows.isEmpty) {
                return const Center(
                  child: Text('لا توجد منتجات بعد. أضف أول منتج للمحل.'),
                );
              }

              return RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(productsProvider(shopId));
                },
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final product = rows[index];
                    final balance =
                        product['balance'] as Map<String, dynamic>;

                    final qty =
                        (balance['on_hand'] as num?)?.toInt() ?? 0;

                    final low =
                        (balance['low_stock_threshold'] as num?)
                                ?.toInt() ??
                            (product['low_stock_threshold'] as num?)
                                ?.toInt() ??
                            0;

                    final color = qty <= 0
                        ? Colors.red
                        : (qty <= low ? Colors.orange : Colors.green);

                    final expiry =
                        DateTime.tryParse('${product['expires_on'] ?? ''}');

                    final now = DateTime.now();
                    final today = DateTime(now.year, now.month, now.day);

                    final expired =
                        expiry != null && expiry.isBefore(today);

                    final imageUrl = product['image_url'] as String?;

                    return Card(
                      child: ListTile(
                        isThreeLine: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 58,
                            height: 58,
                            child: imageUrl == null
                                ? CircleAvatar(
                                    backgroundColor: Theme.of(context)
                                        .colorScheme
                                        .primaryContainer,
                                    child: const Icon(
                                      Icons.inventory_2_outlined,
                                    ),
                                  )
                                : Image.network(
                                    imageUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        const Icon(
                                      Icons.broken_image_outlined,
                                    ),
                                  ),
                          ),
                        ),
                        title: Text(
                          '${product['name']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${money((product['sale_price_yer'] as num?)?.toDouble() ?? 0)} • ${product['sku'] ?? 'بدون رقم صنف'}',
                            ),
                            if (product['barcode'] != null)
                              Text(
                                'باركود: ${product['barcode']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            if (product['expires_on'] != null)
                              Text(
                                expired
                                    ? 'منتهي الصلاحية: ${product['expires_on']}'
                                    : 'ينتهي: ${product['expires_on']}',
                                style: TextStyle(
                                  color: expired ? Colors.red : Colors.orange,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '$qty قطعة',
                              style: TextStyle(
                                color: color,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Text(
                              'المخزون',
                              style: TextStyle(fontSize: 11),
                            ),
                          ],
                        ),
                        onTap: () => _showProductEditor(
                          context,
                          ref,
                          shopId,
                          product: product,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _showProductEditor(
    BuildContext context,
    WidgetRef ref,
    String shopId, {
    Map<String, dynamic>? product,
  }) async {
    final editing = product != null;
    var canSetCost = editing;

    if (!editing) {
      try {
        canSetCost = await ref.read(supabaseProvider).rpc(
          'can_shop',
          params: {
            'p_shop_id': shopId,
            'p_permission': 'products.cost_edit',
          },
        ) as bool;
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'تعذر التحقق من صلاحية التكلفة: $error',
              ),
            ),
          );
        }
        return;
      }
    }

    final name = TextEditingController(
      text: '${product?['name'] ?? ''}',
    );

    final price = TextEditingController(
      text: '${product?['sale_price_yer'] ?? ''}',
    );

    final cost = TextEditingController();
    final qty = TextEditingController(text: '0');

    final barcode = TextEditingController(
      text: '${product?['barcode'] ?? ''}',
    );

    final sku = TextEditingController(
      text: '${product?['sku'] ?? ''}',
    );

    final brand = TextEditingController(
      text: '${product?['brand'] ?? ''}',
    );

    final description = TextEditingController(
      text: '${product?['description'] ?? ''}',
    );

    final batch = TextEditingController(
      text: '${product?['batch_number'] ?? ''}',
    );

    final manufactured = TextEditingController(
      text: '${product?['manufactured_on'] ?? ''}',
    );

    final expires = TextEditingController(
      text: '${product?['expires_on'] ?? ''}',
    );

    final formKey = GlobalKey<FormState>();

    Uint8List? selectedImageBytes;
    XFile? selectedImage;
    bool saving = false;

    final productRequestKey = _uuidV4();

    await showDialog<void>(
      context: context,
      barrierDismissible: !saving,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> chooseImage() async {
              final picked = await ImagePicker().pickImage(
                source: ImageSource.gallery,
                imageQuality: 84,
                maxWidth: 1600,
              );

              if (picked == null) return;

              final bytes = await picked.readAsBytes();

              setDialogState(() {
                selectedImage = picked;
                selectedImageBytes = bytes;
              });
            }

            Future<void> chooseDate(
              TextEditingController controller,
            ) async {
              final initial =
                  DateTime.tryParse(controller.text) ?? DateTime.now();

              final value = await showDatePicker(
                context: context,
                initialDate: initial,
                firstDate: DateTime(1990),
                lastDate: DateTime(2100),
                builder: (context, child) => Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              );

              if (value != null) {
                controller.text =
                    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
              }
            }

            return AlertDialog(
              title: Text(
                editing ? 'تعديل المنتج' : 'إضافة منتج',
              ),
              content: SizedBox(
                width: 480,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: InkWell(
                            onTap: chooseImage,
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              width: 132,
                              height: 112,
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: selectedImageBytes != null
                                  ? Image.memory(
                                      selectedImageBytes!,
                                      fit: BoxFit.cover,
                                    )
                                  : (product?['image_url'] != null
                                      ? Image.network(
                                          '${product['image_url']}',
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                            Icons.add_a_photo_outlined,
                                            size: 32,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.add_a_photo_outlined,
                                          size: 32,
                                        )),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: chooseImage,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('اختيار صورة المنتج'),
                        ),
                        _field(name, 'اسم المنتج'),
                        _field(
                          price,
                          'سعر البيع بالريال اليمني',
                          numeric: true,
                        ),
                        if (!editing && canSetCost)
                          _field(
                            cost,
                            'سعر التكلفة بالريال اليمني',
                            numeric: true,
                          ),
                        if (!editing && canSetCost)
                          _field(
                            qty,
                            'الكمية الابتدائية',
                            numeric: true,
                          ),
                        if (!canSetCost)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 10),
                            child: Text(
                              'تستطيع إضافة المنتج دون تكلفة أو رصيد افتتاحي. إدخال التكلفة والرصيد يحتاج صلاحية المالك.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        _field(
                          sku,
                          'رمز الصنف / SKU',
                          required: false,
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _field(
                                barcode,
                                'الباركود (اختياري)',
                                required: false,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: IconButton(
                                tooltip: 'توليد رقم باركود',
                                onPressed: () => setDialogState(
                                  () {
                                    barcode.text = DateTime.now()
                                        .microsecondsSinceEpoch
                                        .toString();
                                  },
                                ),
                                icon: const Icon(Icons.auto_awesome),
                              ),
                            ),
                          ],
                        ),
                        if (barcode.text.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: BarcodeWidget(
                              barcode: Barcode.code128(),
                              data: barcode.text.trim(),
                              width: 220,
                              height: 54,
                              drawText: true,
                            ),
                          ),
                        _field(
                          brand,
                          'الماركة',
                          required: false,
                        ),
                        _field(
                          description,
                          'الوصف',
                          required: false,
                          maxLines: 2,
                        ),
                        _field(
                          batch,
                          'رقم التشغيلة / الدفعة',
                          required: false,
                        ),
                        _dateField(
                          context,
                          manufactured,
                          'تاريخ الإنتاج',
                          () => chooseDate(manufactured),
                        ),
                        _dateField(
                          context,
                          expires,
                          'تاريخ الانتهاء',
                          () => chooseDate(expires),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: const Text('إلغاء'),
                ),
                FilledButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;

                          final manufacturedDate =
                              manufactured.text.trim().isEmpty
                                  ? null
                                  : DateTime.tryParse(
                                      manufactured.text.trim(),
                                    );

                          final expiryDate =
                              expires.text.trim().isEmpty
                                  ? null
                                  : DateTime.tryParse(
                                      expires.text.trim(),
                                    );

                          if (manufactured.text.isNotEmpty &&
                                  manufacturedDate == null ||
                              expires.text.isNotEmpty &&
                                  expiryDate == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'أدخل التاريخ بصيغة صحيحة',
                                ),
                              ),
                            );
                            return;
                          }

                          if (manufacturedDate != null &&
                              expiryDate != null &&
                              expiryDate.isBefore(manufacturedDate)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'تاريخ الانتهاء لا يمكن أن يسبق تاريخ الإنتاج',
                                ),
                              ),
                            );
                            return;
                          }

                          setDialogState(() => saving = true);

                          try {
                            final client = ref.read(supabaseProvider);
                            String productId;

                            if (editing) {
                              productId = product!['id'] as String;

                              await client.from('products').update({
                                'name': name.text.trim(),
                                'sale_price_yer': num.parse(price.text),
                                'sku': sku.text.trim().isEmpty
                                    ? null
                                    : sku.text.trim(),
                                'brand': brand.text.trim().isEmpty
                                    ? null
                                    : brand.text.trim(),
                                'description':
                                    description.text.trim().isEmpty
                                        ? null
                                        : description.text.trim(),
                                'manufactured_on': manufacturedDate == null
                                    ? null
                                    : manufacturedDate
                                        .toIso8601String()
                                        .substring(0, 10),
                                'expires_on': expiryDate == null
                                    ? null
                                    : expiryDate
                                        .toIso8601String()
                                        .substring(0, 10),
                                'batch_number': batch.text.trim().isEmpty
                                    ? null
                                    : batch.text.trim(),
                              }).eq('id', productId).eq('shop_id', shopId);

                              await client
                                  .from('product_barcodes')
                                  .delete()
                                  .eq('shop_id', shopId)
                                  .eq('product_id', productId);

                              if (barcode.text.trim().isNotEmpty) {
                                await client
                                    .from('product_barcodes')
                                    .insert({
                                  'shop_id': shopId,
                                  'product_id': productId,
                                  'barcode': barcode.text.trim(),
                                });
                              }
                            } else {
                              final result = await client.rpc(
                                'create_product',
                                params: {
                                  'p_shop_id': shopId,
                                  'p_name': name.text.trim(),
                                  'p_sale_price_yer': price.text.trim(),
                                  'p_cost_yer': canSetCost
                                      ? (cost.text.trim().isEmpty
                                          ? '0'
                                          : cost.text.trim())
                                      : '0',
                                  'p_opening_qty': canSetCost
                                      ? int.parse(qty.text)
                                      : 0,
                                  'p_barcode':
                                      barcode.text.trim().isEmpty
                                          ? null
                                          : barcode.text.trim(),
                                  'p_low_stock_threshold': 0,
                                  'p_idempotency_key': productRequestKey,
                                  'p_sku': sku.text.trim().isEmpty
                                      ? null
                                      : sku.text.trim(),
                                  'p_description':
                                      description.text.trim().isEmpty
                                          ? null
                                          : description.text.trim(),
                                  'p_brand': brand.text.trim().isEmpty
                                      ? null
                                      : brand.text.trim(),
                                },
                              );

                              productId = result['product_id'] as String;

                              await client.from('products').update({
                                'manufactured_on': manufacturedDate == null
                                    ? null
                                    : manufacturedDate
                                        .toIso8601String()
                                        .substring(0, 10),
                                'expires_on': expiryDate == null
                                    ? null
                                    : expiryDate
                                        .toIso8601String()
                                        .substring(0, 10),
                                'batch_number': batch.text.trim().isEmpty
                                    ? null
                                    : batch.text.trim(),
                              }).eq('id', productId).eq('shop_id', shopId);
                            }

                            if (selectedImage != null &&
                                selectedImageBytes != null) {
                              await client
                                  .from('product_images')
                                  .update({'is_primary': false})
                                  .eq('shop_id', shopId)
                                  .eq('product_id', productId);

                              final extension = selectedImage!.name
                                  .split('.')
                                  .last
                                  .toLowerCase();

                              final safeExtension = [
                                'jpg',
                                'jpeg',
                                'png',
                                'webp',
                              ].contains(extension)
                                  ? extension
                                  : 'jpg';

                              final path =
                                  '$shopId/products/$productId/${DateTime.now().microsecondsSinceEpoch}.$safeExtension';

                              final contentType = safeExtension == 'png'
                                  ? 'image/png'
                                  : (safeExtension == 'webp'
                                      ? 'image/webp'
                                      : 'image/jpeg');

                              await client.storage
                                  .from('shop-assets')
                                  .uploadBinary(
                                path,
                                selectedImageBytes!,
                                fileOptions: FileOptions(
                                  contentType: contentType,
                                  upsert: false,
                                ),
                              );

                              await client.from('product_images').insert({
                                'shop_id': shopId,
                                'product_id': productId,
                                'storage_path': path,
                                'is_primary': true,
                                'sort_order': 0,
                              });
                            }

                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext);
                            }

                            ref.invalidate(productsProvider(shopId));
                          } catch (error) {
                            setDialogState(() => saving = false);

                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'تعذر حفظ المنتج: $error',
                                ),
                              ),
                            );
                          }
                        },
                  icon: saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(
                    saving ? 'جارٍ الحفظ' : 'حفظ المنتج',
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    for (final controller in [
      name,
      price,
      cost,
      qty,
      barcode,
      sku,
      brand,
      description,
      batch,
      manufactured,
      expires,
    ]) {
      controller.dispose();
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool numeric = false,
    bool required = true,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: controller,
        maxLines: maxLines,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        validator: (value) {
          if (required && (value == null || value.trim().isEmpty)) {
            return 'هذا الحقل مطلوب';
          }

          if (numeric &&
              value != null &&
              value.trim().isNotEmpty &&
              num.tryParse(value) == null) {
            return 'أدخل رقماً صحيحاً';
          }

          return null;
        },
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  Widget _dateField(
    BuildContext context,
    TextEditingController controller,
    String label,
    VoidCallback onTap,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: controller,
        readOnly: true,
        onTap: onTap,
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: IconButton(
            onPressed: onTap,
            icon: const Icon(Icons.calendar_month),
          ),
        ),
      ),
    );
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(
      16,
      (_) => random.nextInt(256),
    );

    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    final hex = bytes
        .map((e) => e.toRadixString(16).padLeft(2, '0'))
        .join();

    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
