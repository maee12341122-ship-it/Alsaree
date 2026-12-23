import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/router/app_router.dart';
import 'core/offline/offline_sync_service.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  // Supabase accepts both the legacy ANON key and the newer publishable key.
  // Keep both names supported so local builds and CI use the same configuration.
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  const supabasePublishableKey =
      String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  final supabaseKey = supabaseAnonKey.isNotEmpty
      ? supabaseAnonKey
      : supabasePublishableKey;

  if (supabaseUrl.isEmpty || supabaseKey.isEmpty) {
    runApp(const _ConfigurationErrorApp());
    return;
  }

  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseKey,
  );

  OfflineSyncService.instance.start(Supabase.instance.client);
  runApp(const ProviderScope(child: DokanManagerApp()));
}

class DokanManagerApp extends ConsumerWidget {
  const DokanManagerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'إدارة المحل',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      routerConfig: router,
    );
  }
}

class _ConfigurationErrorApp extends StatelessWidget {
  const _ConfigurationErrorApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
        locale: const Locale('ar'),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(Icons.settings_ethernet, size: 52),
                    SizedBox(height: 16),
                    Text('إعداد الاتصال بقاعدة البيانات مطلوب',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    SizedBox(height: 8),
                    Text(
                      'لم تصل إعدادات Supabase إلى نسخة التطبيق. أعد بناء APK مع '
                      '--dart-define=SUPABASE_URL=... ومع أحد المفتاحين '
                      'SUPABASE_ANON_KEY أو SUPABASE_PUBLISHABLE_KEY. '
                      'وفي Codemagic تأكد من وجودهما في مجموعة supabase_config.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
