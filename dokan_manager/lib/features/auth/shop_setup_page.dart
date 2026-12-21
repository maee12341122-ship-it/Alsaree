import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/supabase_providers.dart';

class ShopSetupPage extends ConsumerStatefulWidget {
  const ShopSetupPage({super.key});
  @override
  ConsumerState<ShopSetupPage> createState() => _ShopSetupPageState();
}

class _ShopSetupPageState extends ConsumerState<ShopSetupPage> {
  final _name = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _createShop() async {
    if (_name.text.trim().length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اكتب اسم المحل')));
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(supabaseProvider).rpc('bootstrap_shop', params: {
        'p_name': _name.text.trim(),
        'p_timezone': 'Asia/Aden',
      });
      ref.invalidate(activeShopProvider);
      if (mounted) context.go('/');
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء المحل: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('إعداد المحل لأول مرة')),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Icon(Icons.storefront, size: 48),
                      const SizedBox(height: 12),
                      const Text('أنشئ ملف المحل', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسم المحل')),
                      const SizedBox(height: 8),
                      const Text('سيتم تعيين حسابك مالكاً للمحل، وإعداد المنطقة الزمنية Asia/Aden وإنشاء قوالب المصروفات الافتراضية القابلة للتعديل.', style: TextStyle(fontSize: 12)),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: _saving ? null : _createShop, child: _saving ? const CircularProgressIndicator() : const Text('إنشاء المحل')),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
