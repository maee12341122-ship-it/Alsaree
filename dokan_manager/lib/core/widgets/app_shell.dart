import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

class _GoHomeIntent extends Intent { const _GoHomeIntent(); }
class _GoProductsIntent extends Intent { const _GoProductsIntent(); }
class _GoSalesIntent extends Intent { const _GoSalesIntent(); }
class _GoSettingsIntent extends Intent { const _GoSettingsIntent(); }

class AppShell extends StatelessWidget {
  const AppShell({required this.child, super.key});
  final Widget child;

  int _indexFor(String location) {
    if (location.startsWith('/products') || location.startsWith('/purchases') ||
        location.startsWith('/invoices') || location.startsWith('/debts') ||
        location.startsWith('/expenses') || location.startsWith('/operations')) return 1;
    if (location.startsWith('/pos') || location.startsWith('/scanner')) return 2;
    if (location.startsWith('/settings')) return 3;
    return 0;
  }

  Future<void> _confirmExit(BuildContext context) async {
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.exit_to_app_rounded),
        title: const Text('تأكيد الخروج'),
        content: const Text('هل تريد إغلاق تطبيق Dokan الآن؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('البقاء في التطبيق')),
          FilledButton.tonal(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('خروج')),
        ],
      ),
    );
    if (shouldExit == true) await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final selectedIndex = _indexFor(location);
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.digit1, control: true): _GoHomeIntent(),
        SingleActivator(LogicalKeyboardKey.digit2, control: true): _GoProductsIntent(),
        SingleActivator(LogicalKeyboardKey.digit3, control: true): _GoSalesIntent(),
        SingleActivator(LogicalKeyboardKey.digit4, control: true): _GoSettingsIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _GoHomeIntent: CallbackAction<_GoHomeIntent>(onInvoke: (_) { context.go('/'); return null; }),
          _GoProductsIntent: CallbackAction<_GoProductsIntent>(onInvoke: (_) { context.go('/products'); return null; }),
          _GoSalesIntent: CallbackAction<_GoSalesIntent>(onInvoke: (_) { context.go('/pos'); return null; }),
          _GoSettingsIntent: CallbackAction<_GoSettingsIntent>(onInvoke: (_) { context.go('/settings'); return null; }),
        },
        child: PopScope<Object?>(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (location != '/') {
              context.go('/');
            } else {
              _confirmExit(context);
            }
          },
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SafeArea(child: child),
              endDrawer: _SectionsDrawer(currentLocation: location),
              bottomNavigationBar: NavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: (index) {
                  const routes = ['/', '/products', '/pos', '/settings'];
                  context.go(routes[index]);
                },
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard_rounded), label: 'الرئيسية'),
                  NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2_rounded), label: 'الإدارة'),
                  NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale_rounded), label: 'المبيعات'),
                  NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings_rounded), label: 'الإعدادات'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionsDrawer extends StatelessWidget {
  const _SectionsDrawer({required this.currentLocation});
  final String currentLocation;

  @override
  Widget build(BuildContext context) {
    const sections = <(String, String, IconData)>[
      ('الرئيسية', '/', Icons.dashboard_outlined),
      ('المنتجات والمخزون', '/products', Icons.inventory_2_outlined),
      ('نقطة البيع', '/pos', Icons.point_of_sale_outlined),
      ('المشتريات', '/purchases', Icons.shopping_cart_outlined),
      ('الفواتير', '/invoices', Icons.receipt_long_outlined),
      ('ديون العملاء', '/debts', Icons.account_balance_wallet_outlined),
      ('المصروفات', '/expenses', Icons.payments_outlined),
      ('الصندوق والتقارير', '/operations', Icons.analytics_outlined),
      ('الإعدادات', '/settings', Icons.settings_outlined),
    ];
    return Drawer(
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          const DrawerHeader(
            decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF102A43), Color(0xFF087E8B)])),
            child: Align(alignment: Alignment.bottomRight, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.storefront_rounded, color: Colors.white, size: 34),
              SizedBox(height: 10),
              Text('Dokan', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
              Text('إدارة محلك بوضوح', style: TextStyle(color: Colors.white70)),
            ])),
          ),
          for (final section in sections)
            ListTile(
              leading: Icon(section.$3),
              title: Text(section.$1),
              selected: currentLocation == section.$2,
              onTap: () { Navigator.pop(context); context.go(section.$2); },
            ),
        ]),
      ),
    );
  }
}
