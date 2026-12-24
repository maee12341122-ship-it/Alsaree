import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_refresh_notifier.dart';
import '../../features/auth/login_page.dart';
import '../../features/auth/shop_setup_page.dart';
import '../../features/dashboard/dashboard_page.dart';
import '../../features/debts/debts_page.dart';
import '../../features/expenses/expenses_page.dart';
import '../../features/invoices/invoices_page.dart';
import '../../features/products/products_page.dart';
import '../../features/purchases/purchases_page.dart';
import '../../features/pOS/pos_page.dart';
import '../../features/reports/reports_page.dart';
import '../../features/scanner/barcode_scanner_page.dart';
import '../../features/settings/settings_page.dart';
import '../../features/operations/operations_page.dart';
import '../widgets/app_shell.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final auth = Supabase.instance.client.auth;
  final refresh = AuthRefreshNotifier(auth.onAuthStateChange);
  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final signedIn = auth.currentSession != null;
      final atLogin = state.matchedLocation == '/login';
      if (!signedIn && !atLogin) return '/login';
      if (signedIn && atLogin) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, __) => const LoginPage()),
      GoRoute(path: '/setup', builder: (_, __) => const ShopSetupPage()),
      ShellRoute(
        builder: (_, __, child) => AppShell(child: child),
        routes: [
          GoRoute(path: '/', builder: (_, __) => const DashboardPage()),
          GoRoute(path: '/products', builder: (_, __) => const ProductsPage()),
          GoRoute(path: '/pos', builder: (_, __) => const PosPage()),
          GoRoute(path: '/scanner', builder: (_, __) => const BarcodeScannerPage()),
          GoRoute(path: '/settings', builder: (_, __) => const SettingsPage()),
          GoRoute(path: '/invoices', builder: (_, __) => const InvoicesPage()),
          GoRoute(path: '/debts', builder: (_, __) => const DebtsPage()),
          GoRoute(path: '/expenses', builder: (_, __) => const ExpensesPage()),
          GoRoute(path: '/purchases', builder: (_, __) => const PurchasesPage()),
          GoRoute(path: '/operations', builder: (_, __) => const OperationsPage()),
          GoRoute(path: '/reports', builder: (_, __) => const ReportsPage()),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    refresh.dispose();
    router.dispose();
  });
  return router;
});
