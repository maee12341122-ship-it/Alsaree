import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/config/supabase_providers.dart';
import '../../core/utils/report_export_service.dart';

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

enum _ReportPeriod { day, week, month, year, custom }

class _DateRange {
  const _DateRange(this.from, this.to);
  final DateTime from;
  final DateTime to;

  int get days => to.difference(from).inDays + 1;
  DateTime get toExclusive => DateTime(to.year, to.month, to.day + 1);
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  _ReportPeriod _period = _ReportPeriod.month;
  DateTime _anchor = DateTime.now();
  DateTime? _customFrom;
  DateTime? _customTo;
  String _currency = 'YER';
  double _exchangeRate = 0;
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _current;
  Map<String, dynamic>? _previous;
  List<Map<String, dynamic>> _series = [];
  String? _shopId;
  String _shopTimezone = 'Asia/Aden';

  static const _labels = <String, String>{
    'net_sales': 'صافي المبيعات',
    'gross_profit': 'إجمالي الربح',
    'net_profit': 'صافي الربح',
    'operating_expenses_paid': 'المصروفات المدفوعة',
    'returns': 'المرتجعات',
    'collections_in_period': 'التحصيلات خلال الفترة',
    'cost_of_goods_sold': 'تكلفة البضاعة المباعة',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  _DateRange _rangeFor(_ReportPeriod period) {
    final date = DateTime(_anchor.year, _anchor.month, _anchor.day);
    switch (period) {
      case _ReportPeriod.day:
        return _DateRange(date, date);
      case _ReportPeriod.week:
        final start = date.subtract(Duration(days: date.weekday - DateTime.monday));
        return _DateRange(start, start.add(const Duration(days: 6)));
      case _ReportPeriod.month:
        return _DateRange(
          DateTime(date.year, date.month),
          DateTime(date.year, date.month + 1, 0),
        );
      case _ReportPeriod.year:
        return _DateRange(DateTime(date.year), DateTime(date.year, 12, 31));
      case _ReportPeriod.custom:
        final from = _customFrom ?? DateTime(date.year, date.month, 1);
        final to = _customTo ?? date;
        return _DateRange(from, to);
    }
  }

  _DateRange _previousRange(_DateRange current) {
    switch (_period) {
      case _ReportPeriod.day:
        final day = current.from.subtract(const Duration(days: 1));
        return _DateRange(day, day);
      case _ReportPeriod.week:
        return _DateRange(
          current.from.subtract(const Duration(days: 7)),
          current.to.subtract(const Duration(days: 7)),
        );
      case _ReportPeriod.month:
        final start = DateTime(current.from.year, current.from.month - 1, 1);
        return _DateRange(start, DateTime(start.year, start.month + 1, 0));
      case _ReportPeriod.year:
        return _DateRange(
          DateTime(current.from.year - 1),
          DateTime(current.from.year - 1, 12, 31),
        );
      case _ReportPeriod.custom:
        final start = current.from.subtract(Duration(days: current.days));
        return _DateRange(start, current.from.subtract(const Duration(days: 1)));
    }
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<Map<String, dynamic>> _fetchSummary(_DateRange range) async {
    final result = await ref.read(supabaseProvider).rpc(
      'report_financial_summary_by_dates',
      params: {
        'p_shop_id': _shopId,
        'p_from': _date(range.from),
        'p_to_exclusive': _date(range.toExclusive),
        'p_report_currency': _currency,
        'p_report_fx_to_yer': _currency == 'YER' ? 1 : _exchangeRate,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  String _seriesGranularity(_DateRange range) {
    if (_period == _ReportPeriod.year) return 'month';
    if (_period == _ReportPeriod.custom && range.days > 90) return 'month';
    if (_period == _ReportPeriod.custom && range.days > 31) return 'week';
    return 'day';
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final shop = await ref.read(activeShopProvider.future);
      _shopId = shop['id'] as String;
      _shopTimezone = shop['timezone'] as String? ?? 'Asia/Aden';

      final settings = await ref.read(supabaseProvider)
          .from('app_settings')
          .select('exchange_rate_yer_per_usd')
          .eq('shop_id', _shopId!)
          .maybeSingle();

      _exchangeRate =
          (settings?['exchange_rate_yer_per_usd'] as num?)?.toDouble() ?? 0;

      if (_currency == 'USD' && _exchangeRate <= 0) {
        throw Exception('سعر صرف الدولار غير محدد. حدده من الإعدادات أولاً.');
      }

      final currentRange = _rangeFor(_period);
      final previousRange = _previousRange(currentRange);

      final current = await _fetchSummary(currentRange);
      final previous = await _fetchSummary(previousRange);
      final granularity = _seriesGranularity(currentRange);

      final seriesResult = await ref.read(supabaseProvider).rpc(
        'report_financial_series',
        params: {
          'p_shop_id': _shopId,
          'p_from': _date(currentRange.from),
          'p_to_exclusive': _date(currentRange.toExclusive),
          'p_granularity': granularity,
          'p_report_currency': _currency,
          'p_report_fx_to_yer': _currency == 'YER' ? 1 : _exchangeRate,
        },
      );

      final series = (seriesResult as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

      if (!mounted) return;

      setState(() {
        _current = current;
        _previous = previous;
        _series = series;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseDate({required bool isStart}) async {
    final current = _rangeFor(_period);

    final selected = await showDatePicker(
      context: context,
      initialDate: isStart ? current.from : current.to,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );

    if (selected == null) return;

    setState(() {
      _period = _ReportPeriod.custom;

      if (isStart) {
        _customFrom = selected;
        _customTo ??= selected;
        if (_customTo!.isBefore(selected)) _customTo = selected;
      } else {
        _customTo = selected;
        _customFrom ??= selected;
        if (_customFrom!.isAfter(selected)) _customFrom = selected;
      }
    });

    await _load();
  }

  String _periodLabel() {
    switch (_period) {
      case _ReportPeriod.day:
        return 'اليوم';
      case _ReportPeriod.week:
        return 'هذا الأسبوع';
      case _ReportPeriod.month:
        return 'هذا الشهر';
      case _ReportPeriod.year:
        return 'هذه السنة';
      case _ReportPeriod.custom:
        return 'فترة مخصصة';
    }
  }

  String _money(dynamic value) {
    final number = (value as num?)?.toDouble() ?? 0;
    return '${NumberFormat('#,##0.##', 'en_US').format(number)} ${_currency == 'YER' ? 'ر.ي' : 'USD'}';
  }

  double _number(Map<String, dynamic>? data, String key) =>
      (data?[key] as num?)?.toDouble() ?? 0;

  double _change(String key) {
    final current = _number(_current, key);
    final previous = _number(_previous, key);

    if (previous == 0) return current == 0 ? 0 : 100;

    return ((current - previous) / previous.abs()) * 100;
  }

  Future<void> _export() async {
    if (_current == null) return;

    final range = _rangeFor(_period);

    final rows = <List<Object?>>[
      ['الفترة', '${_date(range.from)} إلى ${_date(range.to)}'],
      ['العملة', _currency],
      if (_currency == 'USD') ['سعر الصرف', '1 USD = $_exchangeRate YER'],
      ..._labels.entries.map((entry) => [entry.value, _current![entry.key] ?? 0]),
    ];

    try {
      await ReportExportService.export(
        title: 'التقرير المالي ${_periodLabel()}',
        columns: const ['البند', 'القيمة'],
        rows: rows,
        format: 'pdf',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تصدير التقرير: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _rangeFor(_period);

    return Directionality(
      textDirection: ui.TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('التقارير والتحليلات'),
          actions: [
            IconButton(
              tooltip: 'تصدير PDF',
              onPressed: _current == null ? null : _export,
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
            IconButton(
              tooltip: 'تحديث',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'الفترة الزمنية',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _periodChip('يومي', _ReportPeriod.day),
                          _periodChip('أسبوعي', _ReportPeriod.week),
                          _periodChip('شهري', _ReportPeriod.month),
                          _periodChip('سنوي', _ReportPeriod.year),
                          _periodChip('مخصص', _ReportPeriod.custom),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _chooseDate(isStart: true),
                              icon: const Icon(Icons.calendar_today_outlined),
                              label: Text('من ${_date(range.from)}'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _chooseDate(isStart: false),
                              icon: const Icon(Icons.event_outlined),
                              label: Text('إلى ${_date(range.to)}'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text(
                            'عملة التقرير',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const Spacer(),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(
                                value: 'YER',
                                label: Text('ريال يمني'),
                              ),
                              ButtonSegment(
                                value: 'USD',
                                label: Text('دولار'),
                              ),
                            ],
                            selected: {_currency},
                            onSelectionChanged: (value) {
                              setState(() => _currency = value.first);
                              _load();
                            },
                          ),
                        ],
                      ),
                      if (_currency == 'USD')
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _exchangeRate > 0
                                ? 'سعر التحويل المعتمد: 1 USD = $_exchangeRate YER'
                                : 'سعر الصرف غير مضبوط',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (_shopTimezone.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'المنطقة الزمنية للمحل: $_shopTimezone',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: LinearProgressIndicator(),
                ),
              if (_error != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              if (_current != null && !_loading) ...[
                const SizedBox(height: 8),
                Text(
                  'نتائج ${_periodLabel()} • ${_date(range.from)} إلى ${_date(range.to)}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 10),
                GridView.count(
                  crossAxisCount:
                      MediaQuery.sizeOf(context).width > 700 ? 3 : 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.45,
                  children: _labels.entries
                      .map((entry) => _metricCard(entry.key, entry.value))
                      .toList(),
                ),
                const SizedBox(height: 18),
                _seriesCard(),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ملاحظات محاسبية',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'التحصيلات تعرض المبالغ المقبوضة خلال الفترة، ولا تُضاف مرة ثانية إلى المبيعات. المشتريات المخزنية لا تُعامل كمصروف تشغيلي؛ الذي يدخل في حساب الربح هو تكلفة البضاعة المباعة.',
                        ),
                        if ((_current?['expenses_missing_exchange_rate'] as num? ?? 0) > 0)
                          Text(
                            'تنبيه: توجد مصروفات بالدولار دون سعر صرف محفوظ.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _periodChip(String label, _ReportPeriod value) => ChoiceChip(
        label: Text(label),
        selected: _period == value,
        onSelected: (_) async {
          setState(() {
            _period = value;
            if (value == _ReportPeriod.custom) {
              _customFrom ??= DateTime(_anchor.year, _anchor.month, 1);
              _customTo ??= DateTime(_anchor.year, _anchor.month, _anchor.day);
            }
          });
          await _load();
        },
      );

  Widget _metricCard(String key, String title) {
    final current = _number(_current, key);
    final previous = _number(_previous, key);
    final change = _change(key);

    final positiveIsGood = key == 'net_sales' ||
        key == 'gross_profit' ||
        key == 'net_profit' ||
        key == 'collections_in_period';

    final good = positiveIsGood ? current >= previous : current <= previous;
    final color = current == previous
        ? Colors.blueGrey
        : good
            ? Colors.green
            : Colors.deepOrange;

    final icon = key == 'net_profit' || key == 'gross_profit'
        ? Icons.account_balance_wallet_outlined
        : key == 'returns'
            ? Icons.assignment_return_outlined
            : key == 'operating_expenses_paid'
                ? Icons.payments_outlined
                : key == 'cost_of_goods_sold'
                    ? Icons.inventory_2_outlined
                    : Icons.trending_up;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            Text(
              _money(current),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 17,
              ),
            ),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Row(
              children: [
                Icon(
                  change >= 0 ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 14,
                  color: color,
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(
                    '${change.abs().toStringAsFixed(1)}% مقارنة بالسابق',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: color),
                  ),
                ),
              ],
            ),
            Text(
              'السابق: ${_money(previous)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _seriesCard() {
    final maxValue = _series.fold<double>(0, (max, row) {
      final value = (row['net_sales'] as num?)?.toDouble() ?? 0;
      return value > max ? value : max;
    });

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'حركة صافي المبيعات داخل الفترة',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              _period == _ReportPeriod.year
                  ? 'توزيع شهري'
                  : _period == _ReportPeriod.week
                      ? 'توزيع يومي خلال الأسبوع'
                      : 'توزيع زمني',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (_series.isEmpty) const Text('لا توجد بيانات لهذه الفترة.'),
            if (_series.isNotEmpty)
              SizedBox(
                height: 164,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _series.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final row = _series[index];
                    final amount =
                        (row['net_sales'] as num?)?.toDouble() ?? 0;
                    final ratio = maxValue <= 0
                        ? 0.0
                        : (amount / maxValue).clamp(0.0, 1.0);

                    final date = DateTime.tryParse('${row['period_start']}');
                    final label = date == null
                        ? '${index + 1}'
                        : _period == _ReportPeriod.year
                            ? DateFormat('MM').format(date)
                            : DateFormat('MM/dd').format(date);

                    return SizedBox(
                      width: 48,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Tooltip(
                            message: _money(amount),
                            child: Text(
                              amount == 0
                                  ? '0'
                                  : NumberFormat.compact().format(amount),
                              style: const TextStyle(fontSize: 10),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Expanded(
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: ratio == 0 ? 0.015 : ratio,
                                widthFactor: 0.72,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(label, style: const TextStyle(fontSize: 10)),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
