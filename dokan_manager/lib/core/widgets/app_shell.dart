import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class AppShell extends StatelessWidget {
  const AppShell({required this.child, super.key});
  final Widget child;

  static const _items = <({String label, String route, IconData icon})>[
    (label: 'الرئيسية', route: '/', icon: Icons.dashboard_outlined),
    (label: 'المنتجات والمخزون', route: '/products', icon: Icons.inventory_2_outlined),
    (label: 'المبيعات ونقطة البيع', route: '/pos', icon: Icons.point_of_sale_outlined),
    (label: 'المشتريات', route: '/purchases', icon: Icons.add_shopping_cart_outlined),
    (label: 'الفواتير', route: '/invoices', icon: Icons.receipt_long_outlined),
    (label: 'ديون العملاء', route: '/debts', icon: Icons.account_balance_wallet_outlined),
    (label: 'المصروفات', route: '/expenses', icon: Icons.payments_outlined),
    (label: 'الصندوق والتقارير', route: '/operations', icon: Icons.analytics_outlined),
    (label: 'الإعدادات', route: '/settings', icon: Icons.settings_outlined),
  ];

  int _indexFor(String location) {
    for (var i = 0; i < _items.length; i++) {
      if (i == 0 && location == '/') return i;
      if (i > 0 && location.startsWith(_items[i].route)) return i;
    }
    if (location.startsWith('/scanner')) return 2;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final selected = _indexFor(location);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: MediaQuery.sizeOf(context).width < 760
            ? AppBar(
                title: Text(_items[selected].label),
                actions: [
                  Builder(builder: (context) => IconButton(
                    tooltip: 'كل الأقسام',
                    icon: const Icon(Icons.menu_open_rounded),
                    onPressed: () => Scaffold.of(context).openEndDrawer(),
                  )),
                ],
              )
            : null,
        endDrawer: Drawer(
          child: SafeArea(
            child: Column(
              children: [
                const UserAccountsDrawerHeader(
                  accountName: Text('إدارة المحل'),
                  accountEmail: Text('القائمة الرئيسية'),
                  currentAccountPicture: CircleAvatar(child: Icon(Icons.storefront_rounded, size: 30)),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (var i = 0; i < _items.length; i++)
                        ListTile(
                          leading: Icon(_items[i].icon),
                          title: Text(_items[i].label),
                          selected: i == selected,
                          onTap: () {
                            Navigator.pop(context);
                            context.go(_items[i].route);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        body: SafeArea(top: MediaQuery.sizeOf(context).width >= 760, child: child),
        bottomNavigationBar: NavigationBar(
          selectedIndex: selected > 2 ? 0 : selected,
          onDestinationSelected: (index) => context.go(_items[index].route),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'الرئيسية'),
            NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'المخزون'),
            NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: 'المبيعات'),
          ],
        ),
      ),
    );
  }
}
