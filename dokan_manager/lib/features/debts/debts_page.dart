import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/utils/uuid.dart';
import '../../core/utils/report_export_service.dart';
import '../../core/offline/local_cache.dart';
import '../../core/offline/offline_sync_service.dart';

class DebtsPage extends ConsumerStatefulWidget {
  const DebtsPage({super.key});
  @override
  ConsumerState<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends ConsumerState<DebtsPage> {
  String? _shopId;
  List<Map<String, dynamic>> _sales = [];
  Map<String, Map<String, dynamic>> _customers = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      final client = ref.read(supabaseProvider);
      final sales = await client.from('sales').select().eq('shop_id', _shopId!).gt('balance_due', 0).neq('status', 'voided').order('created_at', ascending: false);
      final customers = await client.from('customers').select('id,name,phone').eq('shop_id', _shopId!);
      if (mounted) setState(() {
        _sales = sales.map((row) => Map<String, dynamic>.from(row)).toList();
        _customers = {for (final row in customers) row['id'] as String: Map<String, dynamic>.from(row)};
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportDebts() async {
    if (_sales.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد ديون للتصدير')));
      return;
    }
    final format = await showDialog<String>(context: context, builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: SimpleDialog(
      title: const Text('تصدير كشف الديون'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'pdf'), child: const Text('PDF / طباعة')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'xlsx'), child: const Text('Excel')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'docx'), child: const Text('Word')),
      ],
    )));
    if (format == null) return;
    try {
      await ReportExportService.export(
        title: 'كشف ديون العملاء',
        columns: const ['العميل', 'رقم الفاتورة', 'تاريخ الفاتورة', 'الإجمالي', 'المدفوع', 'المتبقي', 'العملة'],
        rows: _sales.map((sale) {
          final customer = _customers[sale['customer_id'] as String?];
          return [customer?['name'] ?? 'غير محدد', sale['invoice_number'], sale['created_at'], sale['total_amount'], sale['paid_amount'], sale['balance_due'], sale['currency']];
        }).toList(),
        format: format,
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء كشف الديون: $error')));
    }
  }

  Future<void> _collect(Map<String, dynamic> sale) async {
    final due = (sale['balance_due'] as num).toDouble();
    final amount = TextEditingController(text: due.toStringAsFixed(2));
    var method = 'cash';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: Text('تحصيل ${sale['invoice_number']}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('المتبقي: ${due.toStringAsFixed(2)} ${sale['currency']}'),
          const SizedBox(height: 10),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ المحصّل')),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(value: method, decoration: const InputDecoration(labelText: 'طريقة التحصيل'), items: const [DropdownMenuItem(value: 'cash', child: Text('نقداً')), DropdownMenuItem(value: 'transfer', child: Text('تحويل')), DropdownMenuItem(value: 'other', child: Text('أخرى'))], onChanged: (v) => setDialogState(() => method = v ?? 'cash')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () async {
            final value = num.tryParse(amount.text);
            final customerId = sale['customer_id'] as String?;
            if (value == null || value <= 0 || value > due || customerId == null || _shopId == null) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تحقق من المبلغ والعميل المرتبط بالفاتورة')));
              return;
            }
            try {
              final key = uuidV4();
              final params = <String, dynamic>{
                'p_shop_id': _shopId,
                'p_customer_id': customerId,
                'p_sale_id': sale['id'],
                'p_amount': value,
                'p_currency': sale['currency'],
                'p_method': method,
                'p_idempotency_key': key,
              };
              await LocalCache.instance.enqueue({
                'id': key, 'type': 'debt_payment', 'shop_id': _shopId,
                'status': 'pending', 'created_at': DateTime.now().toIso8601String(),
                'params': params,
                'local_summary': {'sale_id': sale['id'], 'amount': value, 'currency': sale['currency']},
              });
              await OfflineSyncService.instance.sync();
              final remaining = (await LocalCache.instance.outbox()).where((e) => e['id'] == key).toList();
              if (dialogContext.mounted) Navigator.pop(dialogContext, true);
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(remaining.isEmpty ? 'تمت مزامنة التحصيل بنجاح' : remaining.first['status'] == 'conflict' ? 'حُفظ التحصيل محلياً ويوجد تعارض: ${remaining.first['last_error']}' : 'حُفظ التحصيل محلياً وسيُزامن عند عودة الإنترنت')));
            } catch (error) {
              if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر تسجيل التحصيل: $error')));
            }
          }, child: const Text('اعتماد التحصيل')),
        ],
      ))),
    );
    amount.dispose();
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('ديون العملاء'), actions: [IconButton(tooltip: 'تصدير كشف الديون', onPressed: _exportDebts, icon: const Icon(Icons.file_download_outlined)), IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center))) : RefreshIndicator(
      onRefresh: _load,
      child: _sales.isEmpty ? ListView(children: const [SizedBox(height: 180), Center(child: Text('لا توجد فواتير عليها مبالغ متبقية'))]) : ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _sales.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final sale = _sales[index];
          final customer = _customers[sale['customer_id'] as String?] ?? <String, dynamic>{};
          return Card(child: ListTile(
            isThreeLine: true,
            leading: const CircleAvatar(child: Icon(Icons.account_balance_wallet_outlined)),
            title: Text('${customer['name'] ?? 'عميل غير محدد'} • ${sale['invoice_number']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('إجمالي ${sale['total_amount']} • مدفوع ${sale['paid_amount']}\nالمتبقي ${sale['balance_due']} ${sale['currency']}'),
            trailing: TextButton(onPressed: () => _collect(sale), child: const Text('تحصيل')),
          ));
        },
      ),
    ),
  ));
}
