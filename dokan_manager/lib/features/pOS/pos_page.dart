import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/supabase_providers.dart';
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
    setState(() => _loading = true);
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      final client = ref.read(supabaseProvider);
      final products = await client.from('products').select().eq('shop_id', _shopId!).eq('is_archived', false).order('name');
      final balances = await client.from('inventory_balances').select('product_id,on_hand').eq('shop_id', _shopId!);
      final qtyById = {for (final row in balances) row['product_id'] as String: (row['on_hand'] as num).toInt()};
      _products = products.map((row) {
        final item = Map<String, dynamic>.from(row);
        item['available_qty'] = qtyById[item['id']] ?? 0;
        return item;
      }).toList();
    } catch (error) {
      _message('تعذر تحميل المنتجات: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredProducts {
    final value = _search.text.trim().toLowerCase();
    if (value.isEmpty) return _products;
    return _products.where((product) {
      final name = '${product['name']}'.toLowerCase();
      final sku = '${product['sku'] ?? ''}'.toLowerCase();
      return name.contains(value) || sku.contains(value);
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
    final fingerprint = '$_currency|$_fxToYerScaled|' +
        (_cart.values.toList()..sort((a, b) => a.productId.compareTo(b.productId)))
            .map((line) => '${line.productId}:${line.quantity}:${line.unitPriceScaled}')
            .join('|');
    if (_pendingCheckoutFingerprint != fingerprint) {
      _pendingCheckoutFingerprint = fingerprint;
      _pendingCheckoutKey = _uuidV4();
    }
    setState(() => _saving = true);
    try {
      final client = ref.read(supabaseProvider);
      final result = await client.rpc('create_sale', params: {
        'p_shop_id': _shopId,
        'p_customer_id': null,
        'p_currency': _currency,
        'p_fx_to_yer': scaledIntToDecimal(_fxToYerScaled, scale: 1000000),
        'p_discount_amount': 0,
        'p_items': _cart.values.map((line) => {
          'product_id': line.productId,
          'quantity': line.quantity,
        }).toList(),
        'p_payments': [{'amount': scaledIntToDecimal(_totalScaled), 'method': 'cash'}],
        'p_idempotency_key': _pendingCheckoutKey,
      });
      _pendingCheckoutKey = null;
      _pendingCheckoutFingerprint = null;
      _message('تم تسجيل البيع بنجاح. رقم الفاتورة: ${result['invoice_number'] ?? result}');
      setState(_cart.clear);
      await _loadProducts();
    } catch (error) {
      _message('لم يتم اعتماد البيع: $error');
      await _loadProducts();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
        _message('تعذر قراءة سعر الصرف المعتمد: $error');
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
                            Expanded(child: Center(child: Icon(Icons.inventory_2, size: 32, color: Theme.of(context).colorScheme.primary))),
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
          FilledButton.icon(onPressed: _saving || _cart.isEmpty ? null : _checkout, icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline), label: const Text('إتمام البيع نقداً')),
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
