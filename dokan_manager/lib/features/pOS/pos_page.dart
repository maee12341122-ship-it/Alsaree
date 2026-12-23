import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/offline/local_cache.dart';
import '../../core/offline/offline_sync_service.dart';
import '../../core/realtime/shop_realtime_provider.dart';
import '../../core/utils/formatters.dart';

class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key});
  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  final _search = TextEditingController();
  final Map<String, _CartLine> _cart = {};
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _customers = [];
  bool _loading = true;
  bool _saving = false;
  String? _shopId;
  String _currency = 'YER';
  int _fxToYerScaled = 1000000;
  String? _pendingCheckoutKey;
  String? _pendingCheckoutFingerprint;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() async {
    if (mounted) setState(() => _loading = true);
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      final client = ref.read(supabaseProvider);
      final products = await client.from('products').select().eq('shop_id', _shopId!).eq('is_archived', false).order('name');
      final balances = await client.from('inventory_balances').select('product_id,on_hand').eq('shop_id', _shopId!);
      final customers = await client.from('customers').select('id,name,phone').eq('shop_id', _shopId!).order('name');
      final settings = await client.from('app_settings').select('exchange_rate_yer_per_usd').eq('shop_id', _shopId!).maybeSingle();
      final onlineFx = decimalToScaledInt(settings?['exchange_rate_yer_per_usd'], scale: 1000000);
      final barcodes = await client.from('product_barcodes').select('product_id,barcode').eq('shop_id', _shopId!);
      final images = await client.from('product_images').select('product_id,storage_path,is_primary').eq('shop_id', _shopId!).order('is_primary', ascending: false);
      final qtyById = {for (final row in balances) row['product_id'] as String: (row['on_hand'] as num).toInt()};
      final barcodeById = <String, String>{};
      for (final row in barcodes) { barcodeById.putIfAbsent(row['product_id'] as String, () => row['barcode'] as String); }
      final imageById = <String, String>{};
      for (final row in images) {
        final id = row['product_id'] as String;
        if (imageById.containsKey(id)) continue;
        try { imageById[id] = await client.storage.from('shop-assets').createSignedUrl(row['storage_path'] as String, 3600); } catch (_) {}
      }
      _customers = customers.map((row) => Map<String, dynamic>.from(row)).toList();
      _products = products.map((row) {
        final item = Map<String, dynamic>.from(row);
        item['available_qty'] = qtyById[item['id']] ?? 0;
        item['barcode'] = barcodeById[item['id']];
        item['image_url'] = imageById[item['id']];
        return item;
      }).toList();
      await LocalCache.instance.saveProducts(_shopId!, _products);
      await LocalCache.instance.saveNamed(_shopId!, 'pos_customers', _customers);
      if (onlineFx > 0) await LocalCache.instance.saveNamed(_shopId!, 'pos_fx_scaled', onlineFx);
      await _applyQueuedStock();
    } catch (error) {
      if (_shopId == null) {
        try { final shop = await ref.read(activeShopProvider.future); _shopId = shop['id'] as String; } catch (_) {}
      }
      if (_shopId != null) {
        final cached = await LocalCache.instance.readProducts(_shopId!);
        final customers = await LocalCache.instance.readNamed(_shopId!, 'pos_customers');
        if (cached != null) {
          _products = cached;
          for (final product in _products) {
            if (product['available_qty'] == null) {
              final balance = product['balance'];
              product['available_qty'] = balance is Map ? ((balance['on_hand'] as num?)?.toInt() ?? 0) : 0;
            }
          }
          _customers = customers is List ? customers.map((e) => Map<String, dynamic>.from(e as Map)).toList() : [];
          await _applyQueuedStock();
          _message('تعمل الآن دون إنترنت. سيتم إرسال الفواتير عند عودة الاتصال.');
        } else {
          _message('لا توجد بيانات منتجات محفوظة للعمل دون إنترنت: $error');
        }
      } else {
        _message('تعذر تحديد المحل: $error');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showOutbox() async {
    if (_shopId == null) return;
    final entries = (await LocalCache.instance.outbox())
        .where((e) => e['shop_id'] == _shopId)
        .toList()
      ..sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('الفواتير المحلية والمزامنة'),
          content: SizedBox(
            width: 420,
            child: entries.isEmpty
                ? const Text('لا توجد عمليات معلقة أو تعارضات.')
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: entries.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final conflict = entry['status'] == 'conflict';
                      final isSale = entry['type'] == 'sale';
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(conflict ? Icons.error_outline : Icons.cloud_upload_outlined,
                            color: conflict ? Colors.red : Colors.orange),
                        title: Text(isSale ? 'فاتورة بيع' : 'فاتورة مشتريات'),
                        subtitle: Text(conflict
                            ? 'تعارض: ${entry['last_error'] ?? 'تحتاج مراجعة'}'
                            : 'بانتظار المزامنة • ${entry['created_at']}'),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إغلاق')),
            FilledButton(onPressed: () async {
              await OfflineSyncService.instance.sync();
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              await _loadProducts();
            }, child: const Text('مزامنة الآن')),
          ],
        ),
      ),
    );
  }

  Future<void> _applyQueuedStock() async {
    if (_shopId == null) return;
    final queue = await LocalCache.instance.outbox();
    for (final entry in queue.where((e) => e['shop_id'] == _shopId && e['status'] == 'pending')) {
      final params = Map<String, dynamic>.from(entry['params'] as Map);
      final items = (params['p_items'] as List? ?? []);
      for (final raw in items) {
        final item = Map<String, dynamic>.from(raw as Map);
        Map<String, dynamic>? product;
        for (final candidate in _products) { if (candidate['id'] == item['product_id']) { product = candidate; break; } }
        if (product == null) continue;
        final qty = (item['quantity'] as num).toInt();
        final current = (product['available_qty'] as num? ?? 0).toInt();
        product['available_qty'] = entry['type'] == 'sale' ? current - qty : current + qty;
      }
    }
  }

  List<Map<String, dynamic>> get _filteredProducts {
    final value = _search.text.trim().toLowerCase();
    if (value.isEmpty) return _products;
    return _products.where((product) {
      final name = '${product['name']}'.toLowerCase();
      final sku = '${product['sku'] ?? ''}'.toLowerCase();
      final barcode = '${product['barcode'] ?? ''}'.toLowerCase();
      return name.contains(value) || sku.contains(value) || barcode.contains(value);
    }).toList();
  }

  int get _totalScaled => _cart.values.fold(0, (sum, line) => sum + line.unitPriceScaled * line.quantity);

  void _add(Map<String, dynamic> product) {
    if (_saving) return;
    final id = product['id'] as String;
    final available = (product['available_qty'] as num).toInt();
    final current = _cart[id]?.quantity ?? 0;
    if (current >= available) {
      _message('الكمية المطلوبة أكبر من المخزون المتاح');
      return;
    }
    setState(() {
      final priceYerScaled = decimalToScaledInt(product['sale_price_yer']);
      final priceScaled = _currency == 'USD'
          ? ((priceYerScaled * 1000000) + (_fxToYerScaled ~/ 2)) ~/ _fxToYerScaled
          : priceYerScaled;
      if (_cart.containsKey(id)) {
        _cart[id]!.quantity++;
      } else {
        _cart[id] = _CartLine(productId: id, name: '${product['name']}', unitPriceScaled: priceScaled, quantity: 1, available: available);
      }
    });
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _shopId == null) return;
    final total = num.parse(scaledIntToDecimal(_totalScaled));
    final paymentController = TextEditingController(text: total.toString());
    String? selectedCustomerId;
    var method = 'cash';
    final formKey = GlobalKey<FormState>();
    final checkout = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
          title: const Text('تأكيد البيع'),
          content: SizedBox(width: 420, child: Form(key: formKey, child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('إجمالي الفاتورة: ${moneyScaled(_totalScaled, currency: _currency)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextFormField(
              controller: paymentController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'المبلغ المدفوع الآن ($_currency)', helperText: 'اكتب 0 لتسجيل الفاتورة كاملة كدين'),
              validator: (value) {
                final amount = num.tryParse(value ?? '');
                if (amount == null || amount < 0 || amount > total) return 'أدخل مبلغاً من صفر إلى إجمالي الفاتورة';
                return null;
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: method,
              decoration: const InputDecoration(labelText: 'طريقة الدفع'),
              items: const [DropdownMenuItem(value: 'cash', child: Text('نقداً')), DropdownMenuItem(value: 'transfer', child: Text('تحويل')), DropdownMenuItem(value: 'other', child: Text('أخرى'))],
              onChanged: (value) => setDialogState(() => method = value ?? 'cash'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              value: selectedCustomerId,
              decoration: const InputDecoration(labelText: 'العميل (إلزامي عند البيع الآجل)'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('بيع نقدي بدون تسجيل عميل')), ..._customers.map((customer) => DropdownMenuItem<String?>(value: customer['id'] as String, child: Text('${customer['name']}')))],
              onChanged: (value) => setDialogState(() => selectedCustomerId = value),
            ),
            Align(alignment: Alignment.centerRight, child: TextButton.icon(
              onPressed: () async {
                final customerId = await _createCustomerQuick();
                if (customerId != null && dialogContext.mounted) setDialogState(() => selectedCustomerId = customerId);
              },
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('إضافة عميل جديد'),
            )),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final paid = num.parse(paymentController.text);
              if (paid < total && selectedCustomerId == null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اختر عميلاً عند وجود مبلغ آجل أو متبقٍ')));
                return;
              }
              Navigator.pop(dialogContext, {'paid': paid, 'method': method, 'customer_id': selectedCustomerId});
            }, child: const Text('اعتماد الفاتورة')),
          ],
        )),
      ),
    );
    paymentController.dispose();
    if (checkout == null) return;
    final paid = checkout['paid'] as num;
    final customerId = checkout['customer_id'] as String?;
    final methodValue = checkout['method'] as String;
    final fingerprint = '$_currency|$_fxToYerScaled|$paid|$customerId|$methodValue|' +
        (_cart.values.toList()..sort((a, b) => a.productId.compareTo(b.productId)))
            .map((line) => '${line.productId}:${line.quantity}:${line.unitPriceScaled}')
            .join('|');
    if (_pendingCheckoutFingerprint != fingerprint) {
      _pendingCheckoutFingerprint = fingerprint;
      _pendingCheckoutKey = _uuidV4();
    }
    setState(() => _saving = true);
    try {
      final params = <String, dynamic>{
        'p_shop_id': _shopId,
        'p_customer_id': customerId,
        'p_currency': _currency,
        'p_fx_to_yer': scaledIntToDecimal(_fxToYerScaled, scale: 1000000),
        'p_discount_amount': 0,
        'p_items': _cart.values.map((line) => {'product_id': line.productId, 'quantity': line.quantity, 'unit_price': scaledIntToDecimal(line.unitPriceScaled)}).toList(),
        'p_payments': paid > 0 ? [{'amount': paid, 'method': methodValue}] : [],
        'p_idempotency_key': _pendingCheckoutKey,
      };
      final queueId = _pendingCheckoutKey!;
      await LocalCache.instance.enqueue({
        'id': queueId, 'type': 'sale', 'shop_id': _shopId,
        'created_at': DateTime.now().toIso8601String(), 'status': 'pending',
        'params': params,
        'local_summary': {'total': total, 'currency': _currency, 'items': params['p_items']},
      });
      await OfflineSyncService.instance.sync();
      Map<String, dynamic>? remaining;
      for (final entry in await LocalCache.instance.outbox()) { if (entry['id'] == queueId) { remaining = entry; break; } }
      _pendingCheckoutKey = null;
      _pendingCheckoutFingerprint = null;
      setState(_cart.clear);
      await _loadProducts();
      if (remaining == null) {
        _message('تمت مزامنة فاتورة البيع بنجاح.');
        if (mounted) context.go('/invoices');
      } else if (remaining['status'] == 'conflict') {
        _message('حُفظت الفاتورة محلياً لكن رفضها الخادم: ${remaining['last_error']}. راجع التعارض قبل إعادة المحاولة.');
      } else {
        _message('تم حفظ فاتورة البيع على الجهاز. ستتم مزامنتها تلقائياً عند عودة الإنترنت.');
      }
    } catch (error) {
      _message('تعذر حفظ الفاتورة محلياً: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _createCustomerQuick() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final createdCustomerId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
        title: const Text('إضافة عميل'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم العميل')),
          const SizedBox(height: 10),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'رقم الهاتف (اختياري)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(onPressed: () async {
            if (name.text.trim().isEmpty || _shopId == null) return;
            try {
              final inserted = await ref.read(supabaseProvider).from('customers').insert({'shop_id': _shopId, 'name': name.text.trim(), 'phone': phone.text.trim().isEmpty ? null : phone.text.trim()}).select('id').single();
              if (dialogContext.mounted) Navigator.pop(dialogContext, inserted['id'] as String);
            } catch (error) {
              if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر إضافة العميل: $error')));
            }
          }, child: const Text('حفظ')),
        ],
      )),
    );
    name.dispose();
    phone.dispose();
    if (createdCustomerId == null) return null;
    await _loadProducts();
    return createdCustomerId;
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _chooseCurrency() async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('عملة الفاتورة'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            RadioListTile<String>(value: 'YER', groupValue: _currency, onChanged: (v) => Navigator.pop(context, v), title: const Text('ريال يمني')),
            RadioListTile<String>(value: 'USD', groupValue: _currency, onChanged: (v) => Navigator.pop(context, v), title: const Text('دولار أمريكي')),
          ]),
        ),
      ),
    );
    if (result == null) return;
    if (result == 'USD') {
      try {
        if (_shopId == null) return;
        final settings = await ref.read(supabaseProvider)
            .from('app_settings')
            .select('exchange_rate_yer_per_usd')
            .eq('shop_id', _shopId!)
            .maybeSingle();
        final exchange = decimalToScaledInt(settings?['exchange_rate_yer_per_usd'], scale: 1000000);
        if (exchange <= 0) {
          _message('يجب على المالك تحديد سعر صرف الدولار في إعدادات المحل أولاً');
          return;
        }
        setState(() { _currency = 'USD'; _fxToYerScaled = exchange; _cart.clear(); });
      } catch (error) {
        if (_shopId != null) {
          final cachedFx = await LocalCache.instance.readNamed(_shopId!, 'pos_fx_scaled');
          final value = (cachedFx as num?)?.toInt() ?? 0;
          if (value > 0) {
            setState(() { _currency = 'USD'; _fxToYerScaled = value; _cart.clear(); });
            _message('تستخدم سعر الصرف المحفوظ سابقاً؛ راجع السعر عند عودة الإنترنت.');
            return;
          }
        }
        _message('لا يوجد سعر صرف محفوظ للعمل دون إنترنت: $error');
      }
    } else {
      setState(() { _currency = 'YER'; _fxToYerScaled = 1000000; _cart.clear(); });
    }
  }


  @override
  Widget build(BuildContext context) {
    if (_shopId != null) {
      ref.listen(shopRealtimeProvider(_shopId!), (_, __) => _loadProducts());
    }
    return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('نقطة البيع'),
            actions: [
              TextButton.icon(onPressed: _chooseCurrency, icon: const Icon(Icons.currency_exchange), label: Text(_currency)),
              IconButton(tooltip: 'مسح باركود', onPressed: () => context.push('/scanner'), icon: const Icon(Icons.qr_code_scanner)),
              IconButton(tooltip: 'الفواتير المحلية والمزامنة', onPressed: _showOutbox, icon: const Icon(Icons.sync)),
              IconButton(tooltip: 'تحديث', onPressed: _loadProducts, icon: const Icon(Icons.refresh)),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 760;
                  final catalog = _buildCatalog();
                  final cart = _buildCart();
                  if (wide) return Row(children: [Expanded(flex: 3, child: catalog), const VerticalDivider(width: 1), Expanded(flex: 2, child: cart)]);
                  return Column(children: [Expanded(child: catalog), SizedBox(height: 250, child: cart)]);
                }),
        ),
      );
  }

  Widget _buildCatalog() => Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ابحث عن اسم السلعة أو رقمها'),
          ),
        ),
        Expanded(
          child: _filteredProducts.isEmpty
              ? const Center(child: Text('لا توجد منتجات مطابقة'))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, childAspectRatio: 1.45, crossAxisSpacing: 8, mainAxisSpacing: 8),
                  itemCount: _filteredProducts.length,
                  itemBuilder: (context, index) {
                    final product = _filteredProducts[index];
                    final qty = (product['available_qty'] as num).toInt();
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: qty > 0 ? () => _add(product) : null,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(child: Center(child: product['image_url'] == null ? Icon(Icons.inventory_2, size: 32, color: Theme.of(context).colorScheme.primary) : Image.network('${product['image_url']}', fit: BoxFit.contain, errorBuilder: (_, __, ___) => Icon(Icons.inventory_2, size: 32, color: Theme.of(context).colorScheme.primary)))),
                            Text('${product['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                            Text(moneyScaled(_currency == 'USD'
                                ? ((decimalToScaledInt(product['sale_price_yer']) * 1000000) + (_fxToYerScaled ~/ 2)) ~/ _fxToYerScaled
                                : decimalToScaledInt(product['sale_price_yer']), currency: _currency)),
                            Text(qty > 0 ? 'متوفر: $qty' : 'نافد', style: TextStyle(fontSize: 11, color: qty > 0 ? Colors.green : Colors.red)),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ]);

  Widget _buildCart() => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [const Text('سلة البيع', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), const Spacer(), Text('${_cart.length} أصناف')]),
          const Divider(),
          Expanded(
            child: _cart.isEmpty
                ? const Center(child: Text('اختر المنتجات لإضافتها إلى الفاتورة'))
                : ListView(children: _cart.values.map((line) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(moneyScaled(line.unitPriceScaled * line.quantity, currency: _currency)),
                    leading: IconButton(onPressed: _saving ? null : () => setState(() { if (line.quantity == 1) { _cart.remove(line.productId); } else { line.quantity--; } }), icon: const Icon(Icons.remove_circle_outline)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('${line.quantity}'),
                      IconButton(onPressed: _saving ? null : () => setState(() { if (line.quantity < line.available) line.quantity++; else _message('لا توجد كمية إضافية'); }), icon: const Icon(Icons.add_circle_outline)),
                      IconButton(onPressed: _saving ? null : () => setState(() => _cart.remove(line.productId)), icon: const Icon(Icons.close, size: 18)),
                    ]),
                  )).toList()),
          ),
          const Divider(),
          Row(children: [const Text('الإجمالي', style: TextStyle(fontWeight: FontWeight.bold)), const Spacer(), Text(moneyScaled(_totalScaled, currency: _currency), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18))]),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _saving || _cart.isEmpty ? null : _checkout, icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline), label: const Text('إتمام البيع / دفع أو آجل')),
        ]),
      );
}

class _CartLine {
  _CartLine({required this.productId, required this.name, required this.unitPriceScaled, required this.quantity, required this.available});
  final String productId;
  final String name;
  final int unitPriceScaled;
  int quantity;
  final int available;
}
