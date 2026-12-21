import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class BarcodeScannerPage extends StatefulWidget {
  const BarcodeScannerPage({super.key});
  @override
  State<BarcodeScannerPage> createState() => _BarcodeScannerPageState();
}

class _BarcodeScannerPageState extends State<BarcodeScannerPage> {
  bool _handled = false;
  String? _message;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled || capture.barcodes.isEmpty) return;
    final code = capture.barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;
    _handled = true;
    try {
      final client = Supabase.instance.client;
      final member = await client.from('shop_members').select('shop_id').eq('user_id', client.auth.currentUser!.id).eq('is_active', true).limit(1).single();
      final result = await client.from('product_barcodes').select('products(id,name,sale_price_yer)').eq('shop_id', member['shop_id']).eq('barcode', code).maybeSingle();
      if (!mounted) return;
      final product = result?['products'];
      setState(() => _message = product == null ? 'لم يتم العثور على منتج بهذا الباركود: $code' : 'المنتج: ${product['name']}\nالسعر: ${product['sale_price_yer']} ريال');
      if (product == null) _handled = false;
    } catch (error) {
      if (mounted) setState(() => _message = 'تعذر البحث عن الباركود: $error');
      _handled = false;
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('مسح الباركود')),
          body: Column(children: [
            Expanded(child: MobileScanner(onDetect: _onDetect)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(_message ?? 'وجّه الكاميرا إلى باركود المنتج', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                OutlinedButton.icon(onPressed: () => setState(() { _handled = false; _message = null; }), icon: const Icon(Icons.refresh), label: const Text('مسح مرة أخرى')),
              ]),
            ),
          ]),
        ),
      );
}
