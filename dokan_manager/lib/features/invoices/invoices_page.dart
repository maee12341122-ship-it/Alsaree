import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/supabase_providers.dart';
import 'invoice_export_service.dart';

class InvoicesPage extends ConsumerStatefulWidget {
  const InvoicesPage({super.key});
  @override
  ConsumerState<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends ConsumerState<InvoicesPage> {
  String? _shopId;
  String _shopName = 'المحل';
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
      _shopName = shop['name'] as String? ?? 'المحل';
      final client = ref.read(supabaseProvider);
      final sales = await client.from('sales').select().eq('shop_id', _shopId!).neq('status', 'voided').order('created_at', ascending: false).limit(200);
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

  Future<InvoiceDocument> _loadInvoice(Map<String, dynamic> sale) async {
    final items = await ref.read(supabaseProvider).from('sale_items').select('product_name_snapshot,quantity,unit_price,line_total').eq('shop_id', _shopId!).eq('sale_id', sale['id']).order('created_at');
    final customer = _customers[sale['customer_id'] as String?];
    return InvoiceDocument(
      shopName: _shopName,
      invoiceNumber: sale['invoice_number'] as String? ?? '',
      date: DateTime.tryParse('${sale['created_at']}') ?? DateTime.now(),
      currency: sale['currency'] as String? ?? 'YER',
      subtotal: sale['subtotal'] as num? ?? sale['total_amount'] as num? ?? 0,
      discount: sale['discount_amount'] as num? ?? 0,
      total: sale['total_amount'] as num? ?? 0,
      paid: sale['paid_amount'] as num? ?? 0,
      balance: sale['balance_due'] as num? ?? 0,
      customerName: customer?['name'] as String? ?? 'عميل نقدي',
      lines: items.map((row) => InvoiceLine(
        name: row['product_name_snapshot'] as String? ?? 'منتج',
        quantity: row['quantity'] as num? ?? 0,
        unitPrice: row['unit_price'] as num? ?? 0,
        total: row['line_total'] as num? ?? 0,
      )).toList(),
    );
  }

  Future<void> _showInvoiceActions(Map<String, dynamic> sale) async {
    try {
      final invoice = await _loadInvoice(sale);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('فاتورة ${invoice.invoiceNumber}', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text('الإجمالي: ${invoice.amount(invoice.total)} • المدفوع: ${invoice.amount(invoice.paid)} • المتبقي: ${invoice.amount(invoice.balance)}'),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _ActionButton(icon: Icons.print, label: 'طباعة A4', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.printInvoice(invoice); }),
                _ActionButton(icon: Icons.receipt_long, label: 'حراري 80mm', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.printInvoice(invoice, thermalWidthMm: 80); }),
                _ActionButton(icon: Icons.receipt, label: 'حراري 58mm', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.printInvoice(invoice, thermalWidthMm: 58); }),
                _ActionButton(icon: Icons.picture_as_pdf, label: 'مشاركة PDF', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.sharePdf(invoice); }),
                _ActionButton(icon: Icons.table_view, label: 'Excel', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.shareExcel(invoice); }),
                _ActionButton(icon: Icons.description_outlined, label: 'Word', onTap: () async { Navigator.pop(sheetContext); await InvoiceExportService.shareWord(invoice); }),
              ]),
            ]),
          )),
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تجهيز الفاتورة: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('الفواتير'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center))) : RefreshIndicator(
      onRefresh: _load,
      child: _sales.isEmpty ? ListView(children: const [SizedBox(height: 180), Center(child: Text('لا توجد فواتير مسجلة'))]) : ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _sales.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final sale = _sales[index];
          final customer = _customers[sale['customer_id'] as String?];
          final due = (sale['balance_due'] as num?)?.toDouble() ?? 0;
          return Card(child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.receipt_long_outlined)),
            title: Text('${sale['invoice_number']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${customer?['name'] ?? 'عميل نقدي'} • ${sale['created_at']}\nالإجمالي ${sale['total_amount']} ${sale['currency']} • المتبقي ${sale['balance_due']}'),
            isThreeLine: true,
            trailing: Icon(due > 0 ? Icons.account_balance_wallet_outlined : Icons.check_circle_outline, color: due > 0 ? Colors.orange : Colors.green),
            onTap: () => _showInvoiceActions(sale),
          ));
        },
      ),
    ),
  ));
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(onPressed: onTap, icon: Icon(icon), label: Text(label));
}
