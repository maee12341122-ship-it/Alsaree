import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/offline/local_cache.dart';
import '../../core/offline/offline_sync_service.dart';
import '../../core/utils/uuid.dart';
import '../../core/utils/report_export_service.dart';

class PurchasesPage extends ConsumerStatefulWidget {
  const PurchasesPage({super.key});
  @override
  ConsumerState<PurchasesPage> createState() => _PurchasesPageState();
}

class _PurchaseLine {
  _PurchaseLine({required this.productId, this.quantity = 1, this.unitCost = 0});
  String productId;
  int quantity;
  double unitCost;
  double get total => quantity * unitCost;
}

class _PurchasesPageState extends ConsumerState<PurchasesPage> {
  String? _shopId;
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _suppliers = [];
  List<Map<String, dynamic>> _purchases = [];
  double _exchangeRate = 0;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted && _products.isEmpty) setState(() { _loading = true; _error = null; });
    var hasCachedData = false;
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;

      final cached = await Future.wait<dynamic>([
        LocalCache.instance.readNamed(_shopId!, 'purchase_products'),
        LocalCache.instance.readNamed(_shopId!, 'purchase_history'),
        LocalCache.instance.readNamed(_shopId!, 'purchase_suppliers'),
        LocalCache.instance.readNamed(_shopId!, 'purchase_fx'),
      ]);
      if (cached[0] is List) {
        _products = (cached[0] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _purchases = cached[1] is List
            ? (cached[1] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList()
            : [];
        _suppliers = cached[2] is List
            ? (cached[2] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList()
            : [];
        _exchangeRate = (cached[3] as num?)?.toDouble() ?? 0;
        await _appendPendingPurchases();
        hasCachedData = true;
        if (mounted) setState(() { _loading = false; _error = null; });
      }

      final client = ref.read(supabaseProvider);
      final rows = await Future.wait<dynamic>([
        client.from('products').select('id,name,sku,sale_price_yer').eq('shop_id', _shopId!).eq('is_archived', false).order('name'),
        client.from('purchases').select().eq('shop_id', _shopId!).neq('status', 'voided').order('created_at', ascending: false).limit(200),
        client.from('app_settings').select('exchange_rate_yer_per_usd').eq('shop_id', _shopId!).maybeSingle(),
        client.from('suppliers').select('id,name,phone').eq('shop_id', _shopId!).order('name'),
      ]).timeout(const Duration(seconds: 4));

      _products = (rows[0] as List).map((e) => Map<String, dynamic>.from(e)).toList();
      _purchases = (rows[1] as List).map((e) => Map<String, dynamic>.from(e)).toList();
      final settings = rows[2] as Map<String, dynamic>?;
      _exchangeRate = (settings?['exchange_rate_yer_per_usd'] as num?)?.toDouble() ?? 0;
      _suppliers = (rows[3] as List).map((e) => Map<String, dynamic>.from(e)).toList();

      await LocalCache.instance.saveNamed(_shopId!, 'purchase_history', _purchases);
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_products', _products);
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_suppliers', _suppliers);
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_fx', _exchangeRate);
      await _appendPendingPurchases();
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (!hasCachedData && mounted) {
        setState(() => _error = 'لا توجد بيانات محفوظة للمشتريات بعد. افتح المحل بالإنترنت مرة واحدة لتحميلها.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _appendPendingPurchases() async {
    if (_shopId == null) return;
    final queued = await LocalCache.instance.outbox();
    for (final entry in queued.where((e) => e['shop_id'] == _shopId && e['type'] == 'purchase')) {
      final localNumber = 'محلي-${entry['id'].toString().substring(0, 8)}';
      if (_purchases.any((row) => row['invoice_number'] == localNumber)) continue;
      final params = Map<String, dynamic>.from(entry['params'] as Map? ?? {});
      final items = (params['p_items'] as List? ?? []).cast<Map>();
      final total = items.fold<double>(0, (sum, item) => sum +
          ((item['quantity'] as num? ?? 0) * (item['unit_cost'] as num? ?? 0)).toDouble());
      _purchases.insert(0, {
        'invoice_number': 'محلي-${entry['id'].toString().substring(0, 8)}',
        'created_at': entry['created_at'],
        'total_amount': total,
        'paid_amount': params['p_paid_amount'] ?? 0,
        'balance_due': '-',
        'currency': params['p_currency'] ?? 'YER',
        'status': entry['status'],
      });
    }
  }

  Future<void> _exportReport() async {
    if (_purchases.isEmpty) { _message('لا توجد بيانات للتصدير'); return; }
    final format = await showDialog<String>(context: context, builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: SimpleDialog(title: const Text('تصدير تقرير المشتريات'), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'pdf'), child: const Text('PDF / طباعة')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'xlsx'), child: const Text('Excel')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'docx'), child: const Text('Word')),
      ]),
    ));
    if (format == null) return;
    try {
      await ReportExportService.export(
        title: 'تقرير المشتريات وإدخال المخزون',
        columns: const ['رقم الفاتورة', 'رقم فاتورة المورد', 'التاريخ', 'الإجمالي', 'المدفوع', 'المتبقي', 'العملة'],
        rows: _purchases.map((row) => [row['invoice_number'], row['supplier_invoice_number'], row['created_at'], row['total_amount'], row['paid_amount'], row['balance_due'], row['currency']]).toList(),
        format: format,
      );
    } catch (error) { _message('تعذر إنشاء التقرير: $error'); }
  }

  Future<void> _addSupplier() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final saved = await showDialog<bool>(context: context, builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إضافة مورد'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المورد')),
          const SizedBox(height: 10),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () async {
            if (name.text.trim().length < 2 || _shopId == null) return;
            try {
              await ref.read(supabaseProvider).from('suppliers').insert({
                'shop_id': _shopId,
                'name': name.text.trim(),
                'phone': phone.text.trim().isEmpty ? null : phone.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx, true);
            } catch (error) {
              if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('تعذر إضافة المورد: $error')));
            }
          }, child: const Text('حفظ')),
        ],
      ),
    ));
    name.dispose();
    phone.dispose();
    if (saved == true) await _load();
  }

  Future<void> _addPurchase() async {
    if (_products.isEmpty) { _message('أضف منتجاً أولاً قبل تسجيل المشتريات'); return; }
    final supplierInvoice = TextEditingController();
    final paid = TextEditingController(text: '0');
    final lines = <_PurchaseLine>[_PurchaseLine(productId: _products.first['id'] as String)];
    String? supplierId;
    var currency = 'YER';
    final formKey = GlobalKey<FormState>();
    double total() => lines.fold<double>(0, (sum, line) => sum + line.total);

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('فاتورة مشتريات متعددة الأصناف'),
          content: SizedBox(
            width: 560,
            child: Form(key: formKey, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String?>(
                  value: supplierId,
                  decoration: const InputDecoration(labelText: 'المورد (اختياري)'),
                  items: [const DropdownMenuItem<String?>(value: null, child: Text('بدون مورد')),
                    ..._suppliers.map((s) => DropdownMenuItem<String?>(value: s['id'] as String, child: Text('${s['name']}')))],
                  onChanged: (v) => setDialogState(() => supplierId = v),
                ),
                Align(alignment: Alignment.centerRight, child: TextButton.icon(
                  onPressed: () async { await _addSupplier(); if (ctx.mounted) setDialogState(() {}); },
                  icon: const Icon(Icons.person_add_alt_1), label: const Text('إضافة مورد'),
                )),
                TextFormField(controller: supplierInvoice, decoration: const InputDecoration(labelText: 'رقم فاتورة المورد (اختياري)')),
                const SizedBox(height: 14),
                Row(children: [
                  const Expanded(child: Text('أصناف الفاتورة', style: TextStyle(fontWeight: FontWeight.bold))),
                  TextButton.icon(onPressed: () => setDialogState(() => lines.add(_PurchaseLine(productId: _products.first['id'] as String))), icon: const Icon(Icons.add), label: const Text('إضافة صنف')),
                ]),
                ...List.generate(lines.length, (index) {
                  final line = lines[index];
                  return Card(margin: const EdgeInsets.only(bottom: 10), child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [Expanded(child: Text('الصنف ${index + 1}', style: const TextStyle(fontWeight: FontWeight.w600))),
                        if (lines.length > 1) IconButton(tooltip: 'حذف الصنف', onPressed: () => setDialogState(() => lines.removeAt(index)), icon: const Icon(Icons.delete_outline, color: Colors.red))]),
                      DropdownButtonFormField<String>(
                        value: line.productId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'المنتج'),
                        items: _products.map((p) => DropdownMenuItem(value: p['id'] as String, child: Text('${p['name']}'))).toList(),
                        onChanged: (v) => setDialogState(() => line.productId = v ?? line.productId),
                      ),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(child: TextFormField(
                          initialValue: '${line.quantity}', keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'الكمية'),
                          validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) <= 0 ? 'كمية غير صحيحة' : null,
                          onChanged: (v) => setDialogState(() => line.quantity = int.tryParse(v) ?? 0),
                        )),
                        const SizedBox(width: 10),
                        Expanded(child: TextFormField(
                          initialValue: line.unitCost == 0 ? '' : '${line.unitCost}',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'تكلفة الوحدة'),
                          validator: (v) => num.tryParse(v ?? '') == null || num.parse(v!) < 0 ? 'تكلفة غير صحيحة' : null,
                          onChanged: (v) => setDialogState(() => line.unitCost = double.tryParse(v) ?? 0),
                        )),
                      ]),
                      Align(alignment: Alignment.centerLeft, child: Text('الإجمالي: ${line.total.toStringAsFixed(2)} $currency')),
                    ]),
                  ));
                }),
                DropdownButtonFormField<String>(
                  value: currency, decoration: const InputDecoration(labelText: 'عملة الفاتورة'),
                  items: const [DropdownMenuItem(value: 'YER', child: Text('ريال يمني')), DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي'))],
                  onChanged: (v) => setDialogState(() => currency = v ?? 'YER'),
                ),
                if (currency == 'USD') Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                  _exchangeRate > 0 ? 'سعر الصرف المحفوظ: $_exchangeRate ريال / دولار' : 'اضبط سعر الصرف من الإعدادات قبل التسجيل',
                  style: TextStyle(color: _exchangeRate > 0 ? Colors.green : Colors.red),
                )),
                const SizedBox(height: 10),
                Text('إجمالي الفاتورة: ${total().toStringAsFixed(2)} $currency', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                TextFormField(
                  controller: paid, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'المدفوع الآن ($currency)'),
                  validator: (v) { final value = num.tryParse(v ?? ''); if (value == null || value < 0) return 'أدخل مبلغاً صحيحاً'; if (value > total()) return 'المدفوع أكبر من الإجمالي'; return null; },
                ),
                const SizedBox(height: 6),
                Text('المتبقي للمورد: ${(total() - (num.tryParse(paid.text) ?? 0)).toStringAsFixed(2)} $currency'),
              ],
            ))),
          ),
          actions: [
            TextButton(onPressed: _saving ? null : () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton.icon(
              onPressed: _saving ? null : () async {
                if (!formKey.currentState!.validate() || _shopId == null) return;
                if (lines.any((line) => line.quantity <= 0 || line.unitCost < 0)) return;
                if (lines.map((line) => line.productId).toSet().length != lines.length) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا تكرر المنتج في أكثر من سطر؛ اجمع كميته في سطر واحد')));
                  return;
                }
                if (currency == 'USD' && _exchangeRate <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('سعر صرف الدولار غير محدد في الإعدادات')));
                  return;
                }
                setDialogState(() => _saving = true);
                try {
                  final key = uuidV4();
                  final items = lines.map((line) => {
                    'product_id': line.productId,
                    'quantity': line.quantity,
                    'unit_cost': line.unitCost,
                  }).toList();
                  final params = <String, dynamic>{
                    'p_shop_id': _shopId,
                    'p_supplier_id': supplierId,
                    'p_supplier_invoice_number': supplierInvoice.text.trim().isEmpty ? null : supplierInvoice.text.trim(),
                    'p_currency': currency,
                    'p_fx_to_yer': currency == 'YER' ? 1 : _exchangeRate,
                    'p_items': items,
                    'p_paid_amount': num.parse(paid.text),
                    'p_idempotency_key': key,
                  };
                  await LocalCache.instance.enqueue({
                    'id': key, 'type': 'purchase', 'shop_id': _shopId,
                    'created_at': DateTime.now().toIso8601String(), 'status': 'pending',
                    'params': params,
                    'local_summary': {'items': items, 'total': total(), 'paid': num.parse(paid.text), 'currency': currency},
                  });
                  OfflineSyncService.instance.syncInBackground();
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (error) {
                  setDialogState(() => _saving = false);
                  if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر حفظ الفاتورة محلياً: $error')));
                }
              },
              icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check),
              label: Text(_saving ? 'جارٍ الحفظ' : 'اعتماد الفاتورة'),
            ),
          ],
        )),
      ),
    );
    supplierInvoice.dispose();
    paid.dispose();
    if (saved == true) await _load();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('المشتريات وإدخال المخزون'), actions: [
        IconButton(tooltip: 'تصدير التقرير', onPressed: _exportReport, icon: const Icon(Icons.file_download_outlined)),
        IconButton(tooltip: 'تحديث', onPressed: _load, icon: const Icon(Icons.refresh)),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addPurchase, icon: const Icon(Icons.add_shopping_cart), label: const Text('فاتورة مشتريات')),
      body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null
        ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center)))
        : RefreshIndicator(onRefresh: _load, child: _purchases.isEmpty
          ? ListView(children: const [SizedBox(height: 180), Center(child: Text('لم تسجل مشتريات بعد'))])
          : ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            itemCount: _purchases.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final purchase = _purchases[index];
              final currency = purchase['currency'] ?? 'YER';
              final status = purchase['status']?.toString();
              return Card(child: ListTile(
                leading: CircleAvatar(child: Icon(status == 'pending' ? Icons.cloud_upload_outlined : Icons.inventory_2_outlined)),
                title: Text('${purchase['invoice_number'] ?? 'فاتورة مشتريات'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('التاريخ: ${purchase['created_at'] ?? '-'}\nالإجمالي ${purchase['total_amount'] ?? '-'} $currency • مدفوع ${purchase['paid_amount'] ?? '-'} • آجل ${purchase['balance_due'] ?? '-'}'),
                isThreeLine: true,
                trailing: status == 'pending' ? const Chip(label: Text('بانتظار المزامنة')) : null,
              ));
            },
          ),
        ),
    ),
  );
}
