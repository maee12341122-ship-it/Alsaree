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

class _PurchasesPageState extends ConsumerState<PurchasesPage> {
  String? _shopId;
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _suppliers = [];
  List<Map<String, dynamic>> _purchases = [];
  double _exchangeRate = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      final client = ref.read(supabaseProvider);
      final products = await client.from('products').select('id,name,sale_price_yer').eq('shop_id', _shopId!).eq('is_archived', false).order('name');
      final purchases = await client.from('purchases').select().eq('shop_id', _shopId!).neq('status', 'voided').order('created_at', ascending: false).limit(100);
      final settings = await client.from('app_settings').select('exchange_rate_yer_per_usd').eq('shop_id', _shopId!).maybeSingle();
      List<Map<String, dynamic>> suppliers = [];
      try {
        final rows = await client.from('suppliers').select('id,name,phone').eq('shop_id', _shopId!).order('name');
        suppliers = rows.map((row) => Map<String, dynamic>.from(row)).toList();
      } catch (_) {}
      _products = products.map((row) => Map<String, dynamic>.from(row)).toList();
      _purchases = purchases.map((row) => Map<String, dynamic>.from(row)).toList();
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_history', _purchases);
      final queued = await LocalCache.instance.outbox();
      for (final entry in queued.where((e) => e['shop_id'] == _shopId && e['type'] == 'purchase')) {
        final summary = Map<String, dynamic>.from(entry['local_summary'] as Map? ?? {});
        _purchases.insert(0, {'invoice_number': 'محلي-${entry['id'].toString().substring(0, 8)}', 'created_at': entry['created_at'], 'total_amount': ((summary['quantity'] as num? ?? 0) * (summary['unit_cost'] as num? ?? 0)), 'paid_amount': summary['paid'] ?? 0, 'balance_due': '-', 'currency': summary['currency'] ?? 'YER', 'status': entry['status']});
      }
      _suppliers = suppliers;
      _exchangeRate = (settings?['exchange_rate_yer_per_usd'] as num?)?.toDouble() ?? 0;
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_products', _products);
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_suppliers', _suppliers);
      await LocalCache.instance.saveNamed(_shopId!, 'purchase_fx', _exchangeRate);
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (_shopId == null) {
        try { final shop = await ref.read(activeShopProvider.future); _shopId = shop['id'] as String; } catch (_) {}
      }
      if (_shopId != null) {
        final products = await LocalCache.instance.readNamed(_shopId!, 'purchase_products');
        final suppliers = await LocalCache.instance.readNamed(_shopId!, 'purchase_suppliers');
        final purchases = await LocalCache.instance.readNamed(_shopId!, 'purchase_history');
        final fx = await LocalCache.instance.readNamed(_shopId!, 'purchase_fx');
        if (products is List) {
          _products = products.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _suppliers = suppliers is List ? suppliers.map((e) => Map<String, dynamic>.from(e as Map)).toList() : [];
          _purchases = purchases is List ? purchases.map((e) => Map<String, dynamic>.from(e as Map)).toList() : [];
          _exchangeRate = (fx as num?)?.toDouble() ?? 0;
          final queued = await LocalCache.instance.outbox();
          for (final entry in queued.where((e) => e['shop_id'] == _shopId && e['type'] == 'purchase')) {
            _purchases.insert(0, {'invoice_number': 'محلي-${entry['id'].toString().substring(0, 8)}', 'created_at': entry['created_at'], 'total_amount': 'بانتظار المزامنة', 'paid_amount': '-', 'balance_due': '-', 'currency': (entry['params'] as Map)['p_currency'], 'status': entry['status']});
          }
          if (mounted) setState(() => _error = null);
        } else if (mounted) {
          setState(() => _error = 'لا توجد بيانات مشتريات ومنتجات محفوظة لهذا الجهاز. اتصل بالإنترنت مرة واحدة لتهيئة البيانات. ($error)');
        }
      } else if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportReport() async {
    if (_purchases.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد بيانات للتصدير')));
      return;
    }
    final format = await showDialog<String>(context: context, builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: SimpleDialog(
      title: const Text('تصدير تقرير المشتريات'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'pdf'), child: const Text('PDF / طباعة')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'xlsx'), child: const Text('Excel')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'docx'), child: const Text('Word')),
      ],
    )));
    if (format == null) return;
    try {
      await ReportExportService.export(
        title: 'تقرير المشتريات وإدخال المخزون',
        columns: const ['رقم الفاتورة', 'رقم فاتورة المورد', 'التاريخ', 'الإجمالي', 'المدفوع', 'المتبقي', 'العملة'],
        rows: _purchases.map((row) => [row['invoice_number'], row['supplier_invoice_number'], row['created_at'], row['total_amount'], row['paid_amount'], row['balance_due'], row['currency']]).toList(),
        format: format,
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء التقرير: $error')));
    }
  }

  Future<void> _addSupplier() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final saved = await showDialog<bool>(context: context, builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('إضافة مورد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المورد')), const SizedBox(height: 10), TextField(controller: phone, decoration: const InputDecoration(labelText: 'رقم الهاتف'))]),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')), FilledButton(onPressed: () async {
        if (name.text.trim().isEmpty || _shopId == null) return;
        try {
          await ref.read(supabaseProvider).from('suppliers').insert({'shop_id': _shopId, 'name': name.text.trim(), 'phone': phone.text.trim().isEmpty ? null : phone.text.trim()});
          if (dialogContext.mounted) Navigator.pop(dialogContext, true);
        } catch (error) {
          if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر إضافة المورد: $error')));
        }
      }, child: const Text('حفظ'))],
    )));
    name.dispose(); phone.dispose();
    if (saved == true) await _load();
  }

  Future<void> _addPurchase() async {
    if (_products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف منتجاً أولاً قبل تسجيل المشتريات')));
      return;
    }
    final supplierInvoice = TextEditingController();
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController();
    final paid = TextEditingController(text: '0');
    final batch = TextEditingController();
    DateTime? manufacturedOn;
    DateTime? expiresOn;
    String productId = _products.first['id'] as String;
    String? supplierId;
    var currency = 'YER';
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<bool>(context: context, builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
      title: const Text('تسجيل مشتريات / إدخال مخزون'),
      content: SizedBox(width: 450, child: Form(key: formKey, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: productId, decoration: const InputDecoration(labelText: 'المنتج'), items: _products.map((p) => DropdownMenuItem(value: p['id'] as String, child: Text('${p['name']}'))).toList(), onChanged: (v) => setDialogState(() => productId = v ?? productId)),
        const SizedBox(height: 10),
        DropdownButtonFormField<String?>(value: supplierId, decoration: const InputDecoration(labelText: 'المورد (اختياري)'), items: [const DropdownMenuItem<String?>(value: null, child: Text('بدون مورد')), ..._suppliers.map((s) => DropdownMenuItem<String?>(value: s['id'] as String, child: Text('${s['name']}')))], onChanged: (v) => setDialogState(() => supplierId = v)),
        Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () async { await _addSupplier(); setDialogState(() {}); }, icon: const Icon(Icons.person_add_alt_1), label: const Text('إضافة مورد'))),
        TextFormField(controller: supplierInvoice, decoration: const InputDecoration(labelText: 'رقم فاتورة المورد (اختياري)')),
        const SizedBox(height: 10),
        TextFormField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية المستلمة'), validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) <= 0 ? 'أدخل كمية صحيحة' : null),
        const SizedBox(height: 10),
        TextFormField(controller: unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'تكلفة الوحدة'), validator: (v) => num.tryParse(v ?? '') == null || num.parse(v!) < 0 ? 'أدخل تكلفة صحيحة' : null),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(value: currency, decoration: const InputDecoration(labelText: 'عملة فاتورة المورد'), items: const [DropdownMenuItem(value: 'YER', child: Text('ريال يمني')), DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي'))], onChanged: (v) => setDialogState(() => currency = v ?? 'YER')),
        const SizedBox(height: 10),
        TextFormField(controller: batch, decoration: const InputDecoration(labelText: 'رقم التشغيلة / الدفعة (اختياري)')),
        ListTile(contentPadding: EdgeInsets.zero, title: const Text('تاريخ الإنتاج'), subtitle: Text(manufacturedOn == null ? 'غير محدد' : _dateText(manufacturedOn!)), trailing: const Icon(Icons.calendar_month), onTap: () async {
          final value = await showDatePicker(context: context, initialDate: manufacturedOn ?? DateTime.now(), firstDate: DateTime(1990), lastDate: DateTime(2100));
          if (value != null) setDialogState(() => manufacturedOn = value);
        }),
        ListTile(contentPadding: EdgeInsets.zero, title: const Text('تاريخ الانتهاء'), subtitle: Text(expiresOn == null ? 'غير محدد' : _dateText(expiresOn!)), trailing: const Icon(Icons.event_busy), onTap: () async {
          final value = await showDatePicker(context: context, initialDate: expiresOn ?? DateTime.now(), firstDate: DateTime(1990), lastDate: DateTime(2100));
          if (value != null) setDialogState(() => expiresOn = value);
        }),
        const SizedBox(height: 6),
        TextFormField(controller: paid, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المدفوع للمورد الآن'), validator: (v) => num.tryParse(v ?? '') == null || num.parse(v!) < 0 ? 'أدخل مبلغاً صحيحاً' : null),
        if (currency == 'USD') Padding(padding: const EdgeInsets.only(top: 8), child: Text(_exchangeRate > 0 ? 'سعر الصرف المعتمد: $_exchangeRate YER/USD' : 'اضبط سعر صرف الدولار من الإعدادات قبل الحفظ', style: TextStyle(color: _exchangeRate > 0 ? Colors.green : Colors.red))),
      ])))),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')), FilledButton(onPressed: () async {
        if (!formKey.currentState!.validate() || _shopId == null) return;
        final qty = int.parse(quantity.text);
        final cost = num.parse(unitCost.text);
        final paidValue = num.parse(paid.text);
        final total = qty * cost;
        if (paidValue > total) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ المدفوع أكبر من إجمالي المشتريات')));
          return;
        }
        if (manufacturedOn != null && expiresOn != null && expiresOn!.isBefore(manufacturedOn!)) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تاريخ الانتهاء لا يمكن أن يسبق تاريخ الإنتاج')));
          return;
        }
        if (currency == 'USD' && _exchangeRate <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('سعر صرف الدولار غير محدد في الإعدادات')));
          return;
        }
        try {
          final operationId = uuidV4();
          final params = <String, dynamic>{
            'p_shop_id': _shopId,
            'p_supplier_id': supplierId,
            'p_supplier_invoice_number': supplierInvoice.text.trim().isEmpty ? null : supplierInvoice.text.trim(),
            'p_currency': currency,
            'p_fx_to_yer': currency == 'YER' ? 1 : _exchangeRate,
            'p_items': [{'product_id': productId, 'quantity': qty, 'unit_cost': cost}],
            'p_paid_amount': paidValue,
            'p_idempotency_key': operationId,
            'p_manufactured_on': manufacturedOn == null ? null : _dateText(manufacturedOn!),
            'p_expires_on': expiresOn == null ? null : _dateText(expiresOn!),
            'p_batch_number': batch.text.trim().isEmpty ? null : batch.text.trim(),
          };
          await LocalCache.instance.enqueue({
            'id': operationId, 'type': 'purchase', 'shop_id': _shopId,
            'created_at': DateTime.now().toIso8601String(), 'status': 'pending',
            'params': params,
            'local_summary': {'product_id': productId, 'quantity': qty, 'unit_cost': cost, 'paid': paidValue, 'currency': currency},
          });
          await OfflineSyncService.instance.sync();
          if (dialogContext.mounted) Navigator.pop(dialogContext, true);
        } catch (error) {
          if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر حفظ المشتريات محلياً: $error')));
        }
      }, child: const Text('اعتماد استلام المخزون'))],
    ))));
    supplierInvoice.dispose(); quantity.dispose(); unitCost.dispose(); paid.dispose(); batch.dispose();
    if (result == true) _load();
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('المشتريات وإدخال المخزون'), actions: [IconButton(tooltip: 'تصدير التقرير', onPressed: _exportReport, icon: const Icon(Icons.file_download_outlined)), IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    floatingActionButton: FloatingActionButton.extended(onPressed: _addPurchase, icon: const Icon(Icons.add_shopping_cart), label: const Text('فاتورة مشتريات')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center))) : RefreshIndicator(
      onRefresh: _load,
      child: _purchases.isEmpty ? ListView(children: const [SizedBox(height: 180), Center(child: Text('لم تسجل مشتريات بعد'))]) : ListView.separated(
        padding: const EdgeInsets.all(12), itemCount: _purchases.length, separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final purchase = _purchases[index];
          return Card(child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
            title: Text('${purchase['invoice_number']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('التاريخ: ${purchase['created_at']}\nالإجمالي ${purchase['total_amount']} ${purchase['currency']} • مدفوع ${purchase['paid_amount']} • آجل ${purchase['balance_due']}'),
            isThreeLine: true,
          ));
        },
      ),
    ),
  ));
}

String _dateText(DateTime date) => '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
