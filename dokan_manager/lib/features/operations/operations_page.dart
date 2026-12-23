import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cross_file/cross_file.dart';
import '../../core/config/supabase_providers.dart';
import '../../core/utils/uuid.dart';
import '../../core/utils/report_export_service.dart';
import '../../core/offline/local_cache.dart';
import '../../core/offline/offline_sync_service.dart';

class OperationsPage extends ConsumerStatefulWidget {
  const OperationsPage({super.key});
  @override ConsumerState<OperationsPage> createState() => _OperationsPageState();
}

class _OperationsPageState extends ConsumerState<OperationsPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 6, vsync: this);
  String? _shopId; bool _loading = true; String? _error;
  List<Map<String,dynamic>> _customerLedger=[]; List<Map<String,dynamic>> _supplierLedger=[]; List<Map<String,dynamic>> _customers=[]; List<Map<String,dynamic>> _suppliers=[]; List<Map<String,dynamic>> _members=[]; List<Map<String,dynamic>> _expiring=[]; List<Map<String,dynamic>> _sessions=[]; List<Map<String,dynamic>> _movements=[]; List<Map<String,dynamic>> _sales=[]; List<Map<String,dynamic>> _saleItems=[];
  Map<String,dynamic>? _financial;
  DateTime _from=DateTime(DateTime.now().year,DateTime.now().month,1); DateTime _to=DateTime.now();
  @override void initState(){super.initState();_load();}
  @override void dispose(){_tabs.dispose();super.dispose();}
  Future<void> _load() async {
    setState(()=>_loading=true);
    try {
      final shop=await ref.read(activeShopProvider.future); final id=shop['id'] as String; final db=ref.read(supabaseProvider);
      final custLedger=await db.from('customer_ledger').select().eq('shop_id',id).order('created_at',ascending:false).limit(500);
      final suppLedger=await db.from('supplier_ledger').select().eq('shop_id',id).order('created_at',ascending:false).limit(500);
      final customers=await db.from('customers').select('id,name,phone').eq('shop_id',id);
      final suppliers=await db.from('suppliers').select('id,name,phone').eq('shop_id',id);
      final members=await db.from('shop_members').select('id,user_id,role,is_active').eq('shop_id',id).order('created_at');
      final expiry=await db.from('products').select('id,name,sku,expires_on,batch_number').eq('shop_id',id).eq('is_archived',false).not('expires_on','is',null).order('expires_on');
      final sessions=await db.from('cash_sessions').select().eq('shop_id',id).order('opened_at',ascending:false).limit(30);
      final movements=await db.from('cash_movements').select().eq('shop_id',id).order('created_at',ascending:false).limit(100);
      final sales=await db.from('sales').select('id,invoice_number,created_at,currency,total_amount,customer_id,status').eq('shop_id',id).neq('status','voided').order('created_at',ascending:false).limit(100);
      if(!mounted)return; setState(()=>_shopId=id);
      _customerLedger=custLedger.map((e)=>Map<String,dynamic>.from(e)).toList(); _supplierLedger=suppLedger.map((e)=>Map<String,dynamic>.from(e)).toList(); _customers=customers.map((e)=>Map<String,dynamic>.from(e)).toList(); _suppliers=suppliers.map((e)=>Map<String,dynamic>.from(e)).toList(); _members=members.map((e)=>Map<String,dynamic>.from(e)).toList(); _expiring=expiry.map((e)=>Map<String,dynamic>.from(e)).toList(); _sessions=sessions.map((e)=>Map<String,dynamic>.from(e)).toList(); _movements=movements.map((e)=>Map<String,dynamic>.from(e)).toList(); _sales=sales.map((e)=>Map<String,dynamic>.from(e)).toList();
      _error=null;
    } catch(e){_error='$e';} finally {if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _report() async {
    try {
      final data=await ref.read(supabaseProvider).rpc('report_financial_summary',params:{'p_shop_id':_shopId,'p_from':_from.toUtc().toIso8601String(),'p_to':_to.add(const Duration(days:1)).toUtc().toIso8601String(),'p_report_currency':'YER','p_report_fx_to_yer':1});
      setState(()=>_financial=Map<String,dynamic>.from(data as Map));
    }catch(e){_message('تعذر إنشاء التقرير: $e');}
  }
  Future<void> _openCash() async {
    final c=TextEditingController(text:'0');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>Directionality(textDirection:TextDirection.rtl,child:AlertDialog(title:const Text('فتح وردية الصندوق'),content:TextField(controller:c,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'الرصيد الافتتاحي بالريال')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('فتح الوردية'))])));
    if(ok==true){try{await ref.read(supabaseProvider).rpc('open_cash_session',params:{'p_shop_id':_shopId,'p_opening_amount':double.parse(c.text)});_message('تم فتح الوردية');_load();}catch(e){_message('تعذر فتح الوردية: $e');}} c.dispose();
  }
  Future<void> _cashMovement() async {
    final open=_sessions.where((s)=>s['status']=='open').toList();if(open.isEmpty){_message('افتح وردية أولاً');return;}
    final amount=TextEditingController();final desc=TextEditingController();var direction='in';var kind='deposit_in';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>Directionality(textDirection:TextDirection.rtl,child:StatefulBuilder(builder:(ctx,setD)=>AlertDialog(title:const Text('إيداع أو سحب من الصندوق'),content:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButtonFormField<String>(value:direction,decoration:const InputDecoration(labelText:'الاتجاه'),items:const [DropdownMenuItem(value:'in',child:Text('إيداع داخل')),DropdownMenuItem(value:'out',child:Text('سحب خارج'))],onChanged:(v)=>setD(()=>direction=v??'in')),TextField(controller:amount,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'المبلغ بالريال')),TextField(controller:desc,decoration:const InputDecoration(labelText:'البيان / السبب'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تسجيل الحركة'))]))));
    if(ok==true){
      kind=direction=='in'?'deposit_in':'withdrawal_out';
      try {
        final key=uuidV4();
        final params={
          'p_shop_id':_shopId,
          'p_session_id':open.first['id'],
          'p_movement_type':kind,
          'p_direction':direction,
          'p_amount':double.parse(amount.text),
          'p_description':desc.text,
          'p_idempotency_key':key,
        };
        await LocalCache.instance.enqueue({
          'id':key,'type':'cash_movement','shop_id':_shopId,
          'status':'pending','created_at':DateTime.now().toIso8601String(),
          'params':params,
        });
        await OfflineSyncService.instance.sync();
        _message('تم حفظ حركة الصندوق محلياً؛ ستتم مزامنتها عند توفر الاتصال');
        _load();
      } catch(e) { _message('تعذر حفظ حركة الصندوق محلياً: $e'); }
    }
    amount.dispose();desc.dispose();
  }
  Future<void> _closeCash(Map<String,dynamic> s) async {
    final c=TextEditingController(text:'${s['expected_amount']??s['opening_amount']??0}'); final note=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>Directionality(textDirection:TextDirection.rtl,child:AlertDialog(title:const Text('إغلاق الوردية والجرد'),content:Column(mainAxisSize:MainAxisSize.min,children:[Text('الرصيد المتوقع: ${s['expected_amount']??s['opening_amount']}'),TextField(controller:c,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'النقد الفعلي عند الجرد')),TextField(controller:note,decoration:const InputDecoration(labelText:'ملاحظات'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('إغلاق وحساب الفرق'))])));
    if(ok==true){try{final r=await ref.read(supabaseProvider).rpc('close_cash_session',params:{'p_shop_id':_shopId,'p_session_id':s['id'],'p_counted_amount':double.parse(c.text),'p_notes':note.text});final m=Map<String,dynamic>.from(r as Map);_message('تم الإغلاق • الفرق: ${m['difference']} ريال');_load();}catch(e){_message('تعذر إغلاق الوردية: $e');}}c.dispose();note.dispose();
  }
  Future<void> _returnSale(Map<String,dynamic> sale) async {
    try {
      final rows = await ref.read(supabaseProvider).from('sale_items')
          .select('id,product_id,product_name_snapshot,quantity,returned_qty,line_total')
          .eq('shop_id', _shopId!).eq('sale_id', sale['id']);
      _saleItems = rows.map((e) => Map<String,dynamic>.from(e)).toList();
    } catch (e) { _message('تعذر تحميل أصناف الفاتورة: $e'); return; }

    final reason = TextEditingController();
    final refund = TextEditingController(text: '0');
    final quantities = {for (final item in _saleItems) item['id'] as String: TextEditingController(text: '0')};
    final conditions = {for (final item in _saleItems) item['id'] as String: 'sellable'};
    var method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('مرتجع الفاتورة ${sale['invoice_number']}'),
          content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: reason, decoration: const InputDecoration(labelText: 'سبب المرتجع')),
              ..._saleItems.map((item) => Card(child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  Text('${item['product_name_snapshot']} • المتاح للإرجاع ${item['quantity'] - item['returned_qty']}'),
                  TextField(controller: quantities[item['id']], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية المرتجعة')),
                  DropdownButtonFormField<String>(
                    value: conditions[item['id']],
                    decoration: const InputDecoration(labelText: 'حالة المنتج'),
                    items: const [
                      DropdownMenuItem(value: 'sellable', child: Text('صالح للبيع')),
                      DropdownMenuItem(value: 'damaged', child: Text('تالف')),
                      DropdownMenuItem(value: 'inspection', child: Text('فحص/حجر')),
                    ],
                    onChanged: (value) => setDialogState(() => conditions[item['id']] = value ?? 'sellable'),
                  ),
                ]),
              ))),
              TextField(controller: refund, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ المسترد (0 إذا سيُخصم من الدين)')),
              DropdownButtonFormField<String>(
                value: method,
                decoration: const InputDecoration(labelText: 'طريقة الاسترداد'),
                items: const [DropdownMenuItem(value: 'cash', child: Text('نقداً')), DropdownMenuItem(value: 'transfer', child: Text('تحويل')), DropdownMenuItem(value: 'other', child: Text('أخرى'))],
                onChanged: (value) => setDialogState(() => method = value ?? 'cash'),
              ),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('اعتماد المرتجع')),
          ],
        )),
      ),
    );
    if (ok == true) {
      try {
        final items = <Map<String,dynamic>>[];
        for (final item in _saleItems) {
          final quantity = int.tryParse(quantities[item['id']]!.text) ?? 0;
          if (quantity > 0) items.add({'sale_item_id': item['id'], 'quantity': quantity, 'item_condition': conditions[item['id']]});
        }
        if (items.isEmpty || reason.text.trim().isEmpty) throw Exception('أدخل السبب وكمية مرتجعة واحدة على الأقل');
        final key = uuidV4();
        final params = <String, dynamic>{
          'p_shop_id': _shopId, 'p_sale_id': sale['id'], 'p_reason': reason.text.trim(),
          'p_items': items, 'p_refund_amount': double.parse(refund.text),
          'p_refund_method': method, 'p_idempotency_key': key,
        };
        await LocalCache.instance.enqueue({
          'id': key, 'type': 'return', 'shop_id': _shopId,
          'status': 'pending', 'created_at': DateTime.now().toIso8601String(),
          'params': params,
          'local_summary': {'sale_id': sale['id'], 'items': items, 'refund_amount': params['p_refund_amount']},
        });
        await OfflineSyncService.instance.sync();
        final remaining = (await LocalCache.instance.outbox()).where((e) => e['id'] == key).toList();
        _message(remaining.isEmpty ? 'تمت مزامنة المرتجع بنجاح' : remaining.first['status'] == 'conflict' ? 'حُفظ المرتجع محلياً ويوجد تعارض: ${remaining.first['last_error']}' : 'حُفظ المرتجع محلياً وسيُزامن عند عودة الإنترنت');
        _load();
      } catch (e) { _message('تعذر اعتماد المرتجع: $e'); }
    }
    reason.dispose(); refund.dispose();
    for (final controller in quantities.values) { controller.dispose(); }
  }
  Future<void> _backup() async {
    try{final db=ref.read(supabaseProvider);final tables=['products','inventory_balances','customers','suppliers','sales','sale_items','sale_payments','purchases','purchase_items','expenses','expense_payments','returns','return_items','cash_sessions','cash_movements'];final out=<String,dynamic>{'generated_at':DateTime.now().toIso8601String(),'shop_id':_shopId,'format_version':1,'tables':{}};for(final t in tables){final data=await db.from(t).select().eq('shop_id',_shopId!);(out['tables'] as Map<String,dynamic>)[t]=data;}final bytes=utf8.encode(const JsonEncoder.withIndent('  ').convert(out));await Share.shareXFiles([XFile.fromData(bytes,name:'alsaree_backup_${DateTime.now().toIso8601String().substring(0,10)}.json',mimeType:'application/json')],text:'نسخة بيانات المحل بصيغة JSON');}catch(e){_message('تعذر إنشاء النسخة: $e');}
  }
  Future<void> _exportExpiry() async {await ReportExportService.export(title:'تقرير صلاحية المنتجات',columns:const ['المنتج','SKU','تاريخ الانتهاء','رقم التشغيلة','الحالة'],rows:_expiring.map((p){final d=DateTime.tryParse('${p['expires_on']}');final days=d==null?null:d.difference(DateTime.now()).inDays;return [p['name'],p['sku'],p['expires_on'],p['batch_number'],days==null?'غير معروف':days<0?'منتهي':days<=30?'ينتهي قريباً':'ساري'];}).toList(),format:'pdf');}
  void _message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(appBar:AppBar(title:const Text('التقارير والصندوق والمرتجعات'),actions:[IconButton(onPressed:_load,icon:const Icon(Icons.refresh))],bottom:TabBar(controller:_tabs,isScrollable:true,tabs:const [Tab(text:'الصندوق اليومي'),Tab(text:'الأرباح والخسائر'),Tab(text:'الصلاحية'),Tab(text:'المرتجعات'),Tab(text:'صلاحيات الفريق'),Tab(text:'كشوف الحسابات')])),body:_loading?const Center(child:CircularProgressIndicator()):_error!=null?Center(child:Text(_error!)):TabBarView(controller:_tabs,children:[_cashTab(),_reportTab(),_expiryTab(),_returnsTab(),_teamTab(),_accountsTab()])));
  Widget _cashTab()=>ListView(padding:const EdgeInsets.all(12),children:[OutlinedButton.icon(onPressed:_cashMovement,icon:const Icon(Icons.swap_vert),label:const Text('إيداع / سحب')),const SizedBox(height:8),FilledButton.icon(onPressed:_openCash,icon:const Icon(Icons.lock_open),label:const Text('فتح وردية جديدة')),const SizedBox(height:12),const Text('الورديات',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),..._sessions.map((s)=>Card(child:ListTile(leading:Icon(s['status']=='open'?Icons.lock_open:Icons.lock),title:Text(s['status']=='open'?'وردية مفتوحة':'وردية مغلقة'),subtitle:Text('افتتاحي ${s['opening_amount']} • متوقع ${s['expected_amount']} • فعلي ${s['counted_amount']??'—'} • الفرق ${s['difference_amount']??'—'}'),trailing:s['status']=='open'?TextButton(onPressed:()=>_closeCash(s),child:const Text('إغلاق وجرد')):null))),const Divider(),const Text('آخر حركات الصندوق',style:TextStyle(fontWeight:FontWeight.bold)),..._movements.map((m)=>ListTile(dense:true,leading:Icon(m['direction']=='in'?Icons.south_west:Icons.north_east),title:Text('${m['movement_type']} • ${m['description']??''}'),subtitle:Text('${m['created_at']}'),trailing:Text('${m['direction']=='in'?'+':'-'}${m['amount']} ${m['currency']}')))]);
  Widget _reportTab()=>ListView(padding:const EdgeInsets.all(16),children:[const Text('تقرير الأرباح والخسائر',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),ListTile(title:const Text('من تاريخ'),subtitle:Text('${_from.year}-${_from.month}-${_from.day}'),trailing:const Icon(Icons.calendar_today),onTap:()async{final d=await showDatePicker(context:context,firstDate:DateTime(2020),lastDate:DateTime.now(),initialDate:_from);if(d!=null)setState(()=>_from=d);}),ListTile(title:const Text('إلى تاريخ'),subtitle:Text('${_to.year}-${_to.month}-${_to.day}'),trailing:const Icon(Icons.calendar_today),onTap:()async{final d=await showDatePicker(context:context,firstDate:_from,lastDate:DateTime.now(),initialDate:_to);if(d!=null)setState(()=>_to=d);}),FilledButton(onPressed:_report,child:const Text('إنشاء التقرير')),if(_financial!=null)..._financial!.entries.map((e)=>Card(child:ListTile(title:Text(_label(e.key)),trailing:Text('${e.value} ${e.key=='expenses_missing_exchange_rate'?'':'ريال'}',style:const TextStyle(fontWeight:FontWeight.bold))))),if(_financial!=null)OutlinedButton.icon(onPressed:()=>ReportExportService.export(title:'تقرير الأرباح والخسائر',columns:const ['البند','القيمة'],rows:_financial!.entries.map((e)=>[_label(e.key),e.value]).toList(),format:'pdf'),icon:const Icon(Icons.print),label:const Text('طباعة التقرير'))]);
  String _label(String k)=>({'gross_sales_before_discount':'المبيعات قبل الخصم','discounts':'الخصومات','sales_after_discount':'المبيعات بعد الخصم','returns':'المرتجعات','net_sales':'صافي المبيعات','cost_of_goods_sold':'تكلفة البضاعة المباعة','gross_profit':'مجمل الربح','operating_expenses_paid':'المصروفات التشغيلية المدفوعة','net_profit':'صافي الربح','collections_in_period':'تحصيلات الديون خلال الفترة','expenses_missing_exchange_rate':'مصروفات ينقصها سعر صرف'}[k]??k);
  Widget _expiryTab()=>ListView(padding:const EdgeInsets.all(12),children:[Row(children:[const Expanded(child:Text('تواريخ صلاحية المنتجات',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold))),IconButton(onPressed:_exportExpiry,icon:const Icon(Icons.picture_as_pdf),tooltip:'تصدير PDF')]),..._expiring.map((p){final d=DateTime.tryParse('${p['expires_on']}');final days=d?.difference(DateTime.now()).inDays??99999;final label=days<0?'منتهي الصلاحية':days<=30?'ينتهي خلال $days يوم':'ساري';return Card(child:ListTile(leading:Icon(Icons.event_busy,color:days<=30?Colors.red:Colors.green),title:Text('${p['name']}'),subtitle:Text('انتهاء: ${p['expires_on']} • تشغيلة: ${p['batch_number']??'—'}'),trailing:Text(label,style:TextStyle(color:days<=30?Colors.red:Colors.green,fontWeight:FontWeight.bold))));}),if(_expiring.isEmpty)const Padding(padding:EdgeInsets.all(30),child:Text('لا توجد منتجات لها تاريخ انتهاء مسجل'))]);


  Widget _accountsTab() {
    final customerNames = {for (final item in _customers) item['id']: item['name']};
    final supplierNames = {for (final item in _suppliers) item['id']: item['name']};
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('كشف حساب العملاء', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ..._customerLedger.map((entry) => ListTile(
        dense: true,
        title: Text('${customerNames[entry['customer_id']] ?? 'عميل'} • ${entry['entry_type']}'),
        subtitle: Text('${entry['created_at']} • ${entry['description'] ?? ''}'),
        trailing: Text('مدين ${entry['debit']} / دائن ${entry['credit']} ${entry['currency']}'),
      )),
      const Divider(),
      const Text('كشف حساب الموردين', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ..._supplierLedger.map((entry) => ListTile(
        dense: true,
        title: Text('${supplierNames[entry['supplier_id']] ?? 'مورد'} • ${entry['entry_type']}'),
        subtitle: Text('${entry['created_at']} • ${entry['description'] ?? ''}'),
        trailing: Text('مدين ${entry['debit']} / دائن ${entry['credit']} ${entry['currency']}'),
      )),
      OutlinedButton.icon(
        onPressed: () => ReportExportService.export(
          title: 'كشوف حساب العملاء والموردين',
          columns: const ['النوع','الاسم','الحركة','مدين','دائن','العملة','التاريخ'],
          rows: [
            ..._customerLedger.map((e) => ['عميل', customerNames[e['customer_id']] ?? '', e['entry_type'], e['debit'], e['credit'], e['currency'], e['created_at']]),
            ..._supplierLedger.map((e) => ['مورد', supplierNames[e['supplier_id']] ?? '', e['entry_type'], e['debit'], e['credit'], e['currency'], e['created_at']]),
          ],
          format: 'pdf',
        ),
        icon: const Icon(Icons.print), label: const Text('تصدير كشوف الحساب PDF'),
      ),
    ]);
  }

  Widget _teamTab() => ListView(padding: const EdgeInsets.all(12), children: [
    const Text('أعضاء المحل وصلاحياتهم', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const Text('تغيير دور عضو موجود فقط. إضافة مستخدم جديد تتم عبر دعوة المالك وإجراء invite-member المهيأ في Supabase.'),
    OutlinedButton.icon(onPressed: _backup, icon: const Icon(Icons.backup), label: const Text('تصدير نسخة احتياطية JSON')),
    ..._members.map((member) => Card(child: ListTile(
      title: Text('عضو ${member['user_id']}'),
      subtitle: Text('الحالة: ${member['is_active'] == true ? 'نشط' : 'موقوف'}'),
      trailing: DropdownButton<String>(
        value: ['owner','manager','cashier','inventory'].contains(member['role']) ? member['role'] as String : 'cashier',
        items: const [
          DropdownMenuItem(value: 'owner', child: Text('مالك')),
          DropdownMenuItem(value: 'manager', child: Text('مدير')),
          DropdownMenuItem(value: 'cashier', child: Text('كاشير')),
          DropdownMenuItem(value: 'inventory', child: Text('مخزون')),
        ],
        onChanged: member['role'] == 'owner' ? null : (role) async {
          if (role == null) return;
          try {
            await ref.read(supabaseProvider).from('shop_members').update({'role': role}).eq('shop_id', _shopId!).eq('id', member['id']);
            _message('تم تحديث صلاحية العضو'); _load();
          } catch (e) { _message('تعذر تغيير الصلاحية: $e'); }
        },
      ),
    ))),
  ]);

  Widget _returnsTab()=>ListView(padding:const EdgeInsets.all(12),children:[const Text('إنشاء مرتجع من فاتورة بيع',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),const Text('اختر الفاتورة، ثم أدخل الكميات وحالة كل صنف. يعيد النظام الصالح للبيع إلى المخزون ويعزل التالف أو قيد الفحص.'),const SizedBox(height:8),..._sales.map((s)=>Card(child:ListTile(title:Text('${s['invoice_number']} • ${s['total_amount']} ${s['currency']}'),subtitle:Text('${s['created_at']} • ${s['status']}'),trailing:TextButton(onPressed:()=>_returnSale(s),child:const Text('مرتجع')))))]);
}
