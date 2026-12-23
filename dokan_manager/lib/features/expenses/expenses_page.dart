import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/utils/uuid.dart';
import '../../core/utils/report_export_service.dart';
import '../../core/offline/local_cache.dart';
import '../../core/offline/offline_sync_service.dart';

class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});
  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  String? _shopId;
  List<Map<String, dynamic>> _expenses = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      final rows = await ref.read(supabaseProvider).from('expenses').select().eq('shop_id', _shopId!).neq('status', 'cancelled').order('due_date', ascending: false);
      if (mounted) setState(() { _expenses = rows.map((e) => Map<String, dynamic>.from(e)).toList(); _error = null; });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportReport() async {
    if (_expenses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد بيانات للتصدير')));
      return;
    }
    final format = await showDialog<String>(context: context, builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: SimpleDialog(
      title: const Text('تصدير تقرير المصروفات'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'pdf'), child: const Text('PDF / طباعة')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'xlsx'), child: const Text('Excel')),
        SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, 'docx'), child: const Text('Word')),
      ],
    )));
    if (format == null) return;
    try {
      await ReportExportService.export(
        title: 'تقرير المصروفات',
        columns: const ['البيان', 'التصنيف', 'تاريخ الاستحقاق', 'الإجمالي', 'المدفوع', 'المتبقي', 'العملة', 'الحالة'],
        rows: _expenses.map((row) => [row['title'], row['category'], row['due_date'], row['amount'], row['paid_amount'], (row['amount'] as num) - (row['paid_amount'] as num), row['currency'], row['status']]).toList(),
        format: format,
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء التقرير: $error')));
    }
  }

  Future<void> _addExpense() async {
    final title = TextEditingController();
    final category = TextEditingController(text: 'تشغيل');
    final amount = TextEditingController();
    var currency = 'YER';
    var dueDate = DateTime.now();
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة مصروف'),
          content: SizedBox(width: 420, child: Form(key: formKey, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: title, decoration: const InputDecoration(labelText: 'بيان المصروف'), validator: (v) => v == null || v.trim().isEmpty ? 'اكتب بيان المصروف' : null),
            const SizedBox(height: 10),
            TextFormField(controller: category, decoration: const InputDecoration(labelText: 'التصنيف'), validator: (v) => v == null || v.trim().isEmpty ? 'اكتب التصنيف' : null),
            const SizedBox(height: 10),
            TextFormField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ'), validator: (v) => num.tryParse(v ?? '') == null || num.parse(v!) <= 0 ? 'أدخل مبلغاً صحيحاً' : null),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(value: currency, decoration: const InputDecoration(labelText: 'العملة'), items: const [DropdownMenuItem(value: 'YER', child: Text('ريال يمني')), DropdownMenuItem(value: 'USD', child: Text('دولار أمريكي'))], onChanged: (v) => setDialogState(() => currency = v ?? 'YER')),
            const SizedBox(height: 10),
            ListTile(contentPadding: EdgeInsets.zero, title: const Text('تاريخ الاستحقاق'), subtitle: Text(_date(dueDate)), trailing: const Icon(Icons.calendar_month), onTap: () async {
              final chosen = await showDatePicker(context: context, initialDate: dueDate, firstDate: DateTime(2000), lastDate: DateTime(2100));
              if (chosen != null) setDialogState(() => dueDate = chosen);
            }),
          ])))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () async {
              if (!formKey.currentState!.validate() || _shopId == null) return;
              try {
                await ref.read(supabaseProvider).from('expenses').insert({
                  'shop_id': _shopId,
                  'title': title.text.trim(),
                  'category': category.text.trim(),
                  'amount': num.parse(amount.text),
                  'currency': currency,
                  'due_date': _date(dueDate),
                });
                if (dialogContext.mounted) Navigator.pop(dialogContext, true);
              } catch (error) {
                if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر حفظ المصروف: $error')));
              }
            }, child: const Text('حفظ المصروف')),
          ],
        )),
      ),
    );
    title.dispose(); category.dispose(); amount.dispose();
    if (saved == true) _load();
  }

  Future<void> _payExpense(Map<String, dynamic> expense) async {
    final remaining = (expense['amount'] as num).toDouble() - (expense['paid_amount'] as num).toDouble();
    final amount = TextEditingController(text: remaining.toStringAsFixed(2));
    var method = 'cash';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('دفع المصروف'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('المتبقي: ${remaining.toStringAsFixed(2)} ${expense['currency']}'),
          const SizedBox(height: 10),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'مبلغ الدفع')),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(value: method, decoration: const InputDecoration(labelText: 'طريقة الدفع'), items: const [DropdownMenuItem(value: 'cash', child: Text('نقداً')), DropdownMenuItem(value: 'transfer', child: Text('تحويل')), DropdownMenuItem(value: 'other', child: Text('أخرى'))], onChanged: (v) => setDialogState(() => method = v ?? 'cash')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')), FilledButton(onPressed: () async {
          final value = num.tryParse(amount.text);
          if (value == null || value <= 0 || value > remaining || _shopId == null) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تحقق من المبلغ المتبقي')));
            return;
          }
          try {
            final key = uuidV4();
            final params = <String, dynamic>{
              'p_shop_id': _shopId,
              'p_expense_id': expense['id'],
              'p_amount': value,
              'p_method': method,
              'p_idempotency_key': key,
            };
            await LocalCache.instance.enqueue({
              'id': key, 'type': 'expense_payment', 'shop_id': _shopId,
              'status': 'pending', 'created_at': DateTime.now().toIso8601String(),
              'params': params,
              'local_summary': {'expense_id': expense['id'], 'amount': value},
            });
            await OfflineSyncService.instance.sync();
            final remaining = (await LocalCache.instance.outbox()).where((e) => e['id'] == key).toList();
            if (dialogContext.mounted) Navigator.pop(dialogContext, true);
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(remaining.isEmpty ? 'تمت مزامنة دفعة المصروف' : remaining.first['status'] == 'conflict' ? 'حُفظت الدفعة محلياً ويوجد تعارض: ${remaining.first['last_error']}' : 'حُفظت دفعة المصروف محلياً وستُزامن عند عودة الإنترنت')));
          } catch (error) {
            if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('تعذر اعتماد الدفعة: $error')));
          }
        }, child: const Text('تأكيد الدفع'))],
      ))),
    );
    amount.dispose();
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('المصروفات'), actions: [IconButton(tooltip: 'تصدير التقرير', onPressed: _exportReport, icon: const Icon(Icons.file_download_outlined)), IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    floatingActionButton: FloatingActionButton.extended(onPressed: _addExpense, icon: const Icon(Icons.add), label: const Text('إضافة مصروف')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center))) : RefreshIndicator(
      onRefresh: _load,
      child: _expenses.isEmpty ? ListView(children: const [SizedBox(height: 180), Center(child: Text('لا توجد مصروفات مسجلة'))]) : ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
        itemCount: _expenses.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final expense = _expenses[index];
          final total = (expense['amount'] as num).toDouble();
          final paid = (expense['paid_amount'] as num).toDouble();
          final remaining = total - paid;
          final isPaid = expense['status'] == 'paid' || remaining <= 0;
          return Card(child: ListTile(
            title: Text('${expense['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${expense['category']} • الاستحقاق ${expense['due_date']}\nالمدفوع ${paid.toStringAsFixed(2)} من ${total.toStringAsFixed(2)} ${expense['currency']}'),
            isThreeLine: true,
            leading: CircleAvatar(child: Icon(isPaid ? Icons.check : Icons.payments_outlined)),
            trailing: isPaid ? const Chip(label: Text('مدفوع')) : TextButton(onPressed: () => _payExpense(expense), child: const Text('دفع')),
          ));
        },
      ),
    ),
  ));
}

String _date(DateTime date) => '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
