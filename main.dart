import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';

const brand = Color(0xFF176B55);
final money = NumberFormat.currency(locale: 'en_BD', symbol: '৳', decimalDigits: 2);
String dateText(int ms) => DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(ms));

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.instance.database;
  runApp(const BarakahApp());
}

class AppDb {
  AppDb._();
  static final instance = AppDb._();
  Database? _db;
  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(p.join(dir, 'barakah_business_v1.db'), version: 1,
      onCreate: (db, version) async {
        await db.execute('''CREATE TABLE products(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, sku TEXT, category TEXT, cost REAL NOT NULL DEFAULT 0, extra_cost REAL NOT NULL DEFAULT 0, price REAL NOT NULL DEFAULT 0, stock REAL NOT NULL DEFAULT 0, low_stock REAL NOT NULL DEFAULT 2, created_at INTEGER NOT NULL)''');
        await db.execute('''CREATE TABLE sales(id INTEGER PRIMARY KEY AUTOINCREMENT, invoice TEXT NOT NULL, customer TEXT, phone TEXT, total REAL NOT NULL, paid REAL NOT NULL, due REAL NOT NULL, method TEXT NOT NULL, due_date INTEGER, created_at INTEGER NOT NULL)''');
        await db.execute('''CREATE TABLE sale_items(id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL, product_id INTEGER NOT NULL, product_name TEXT NOT NULL, qty REAL NOT NULL, unit_price REAL NOT NULL, unit_cost REAL NOT NULL, line_total REAL NOT NULL)''');
        await db.execute('''CREATE TABLE expenses(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, category TEXT NOT NULL, amount REAL NOT NULL, note TEXT, created_at INTEGER NOT NULL)''');
        await db.execute('''CREATE TABLE due_payments(id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL, amount REAL NOT NULL, method TEXT NOT NULL, created_at INTEGER NOT NULL)''');
      });
    return _db!;
  }

  Future<int> addProduct({required String name, String sku = '', String category = '', required double cost, required double extra, required double price, required double stock, required double low}) async {
    final db = await database;
    return db.insert('products', {'name':name.trim(),'sku':sku.trim(),'category':category.trim(),'cost':cost,'extra_cost':extra,'price':price,'stock':stock,'low_stock':low,'created_at':DateTime.now().millisecondsSinceEpoch});
  }
  Future<List<Map<String,Object?>>> products() async => (await database).query('products', orderBy:'name COLLATE NOCASE');
  Future<List<Map<String,Object?>>> sales() async => (await database).query('sales', orderBy:'created_at DESC');
  Future<List<Map<String,Object?>>> expenses() async => (await database).query('expenses', orderBy:'created_at DESC');
  Future<Map<String,Object?>?> saleDetails(int id) async { final db=await database; final s=await db.query('sales',where:'id = ?',whereArgs:[id],limit:1); if(s.isEmpty)return null; final it=await db.query('sale_items',where:'sale_id = ?',whereArgs:[id]); return {'sale':s.first,'items':it}; }
  Future<void> createSale({required Map<String,Object?> product, required double qty, required double price, required String customer, required String phone, required double paid, required String method, int? dueDate}) async {
    final db = await database;
    await db.transaction((txn) async {
      final stock = (product['stock'] as num).toDouble();
      if (qty <= 0 || qty > stock) throw Exception('স্টকে পর্যাপ্ত পণ্য নেই। বর্তমান স্টক: $stock');
      final total = qty * price;
      if (paid < 0 || paid > total) throw Exception('জমার পরিমাণ সঠিক নয়।');
      final now = DateTime.now().millisecondsSinceEpoch;
      final invoice = 'BC-${DateFormat('yyMMdd-HHmmss').format(DateTime.now())}';
      final saleId = await txn.insert('sales', {'invoice':invoice,'customer':customer.trim(),'phone':phone.trim(),'total':total,'paid':paid,'due':total-paid,'method':method,'due_date':dueDate,'created_at':now});
      await txn.insert('sale_items', {'sale_id':saleId,'product_id':product['id'],'product_name':product['name'],'qty':qty,'unit_price':price,'unit_cost':(product['cost'] as num).toDouble()+(product['extra_cost'] as num).toDouble(),'line_total':total});
      await txn.update('products', {'stock':stock-qty}, where:'id = ?', whereArgs:[product['id']]);
    });
  }
  Future<void> addExpense(String title,String category,double amount,String note) async {
    await (await database).insert('expenses', {'title':title,'category':category,'amount':amount,'note':note,'created_at':DateTime.now().millisecondsSinceEpoch});
  }
  Future<void> collectDue(int saleId,double amount,String method) async {
    final db=await database;
    await db.transaction((txn) async {
      final rows=await txn.query('sales',where:'id = ?',whereArgs:[saleId],limit:1);
      if(rows.isEmpty) throw Exception('বিক্রয় পাওয়া যায়নি');
      final row=rows.first; final due=(row['due'] as num).toDouble();
      if(amount<=0 || amount>due) throw Exception('পরিশোধের পরিমাণ বকেয়ার চেয়ে বেশি বা শূন্য।');
      await txn.insert('due_payments',{'sale_id':saleId,'amount':amount,'method':method,'created_at':DateTime.now().millisecondsSinceEpoch});
      await txn.update('sales',{'paid':(row['paid'] as num).toDouble()+amount,'due':due-amount},where:'id = ?',whereArgs:[saleId]);
    });
  }
  Future<Map<String,double>> summary() async {
    final db=await database;
    final now=DateTime.now(); final start=DateTime(now.year,now.month,now.day).millisecondsSinceEpoch;
    final s=await db.rawQuery('SELECT COALESCE(SUM(total),0) total, COALESCE(SUM(paid),0) paid, COALESCE(SUM(due),0) due FROM sales WHERE created_at >= ?',[start]);
    final e=await db.rawQuery('SELECT COALESCE(SUM(amount),0) amount FROM expenses WHERE created_at >= ?',[start]);
    final allDue=await db.rawQuery('SELECT COALESCE(SUM(due),0) due FROM sales');
    return {'sales':(s.first['total'] as num).toDouble(),'paid':(s.first['paid'] as num).toDouble(),'dueToday':(s.first['due'] as num).toDouble(),'expense':(e.first['amount'] as num).toDouble(),'allDue':(allDue.first['due'] as num).toDouble()};
  }
}

class BarakahApp extends StatelessWidget {
  const BarakahApp({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(title:'Barakah Business Manager',debugShowCheckedModeBanner:false,theme:ThemeData(colorScheme:ColorScheme.fromSeed(seedColor:brand),useMaterial3:true,scaffoldBackgroundColor:const Color(0xFFF5F7F6)),home:const MainShell());
}

class MainShell extends StatefulWidget { const MainShell({super.key}); @override State<MainShell> createState()=>_MainShellState(); }
class _MainShellState extends State<MainShell> {
  int tab=0; int refresh=0;
  void changed(){setState(()=>refresh++);}
  @override Widget build(BuildContext context){
    final pages=[DashboardPage(key:ValueKey('d$refresh'),onNavigate:(i)=>setState(()=>tab=i)),ProductsPage(key:ValueKey('p$refresh'),onChanged:changed),SalesPage(key:ValueKey('s$refresh'),onChanged:changed),DuesPage(key:ValueKey('u$refresh'),onChanged:changed),MorePage(key:ValueKey('m$refresh'),onChanged:changed)];
    return Scaffold(appBar:AppBar(title:const Text('Barakah Service Centre',style:TextStyle(fontWeight:FontWeight.w800)),actions:[IconButton(onPressed:()=>showAboutDialog(context:context,applicationName:'Barakah Business Manager',applicationVersion:'0.2.0',children:[const Text('অফলাইন হিসাবের প্রাথমিক সংস্করণ।')]),icon:const Icon(Icons.info_outline))]),body:pages[tab],bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const [NavigationDestination(icon:Icon(Icons.dashboard_outlined),label:'হোম'),NavigationDestination(icon:Icon(Icons.inventory_2_outlined),label:'পণ্য'),NavigationDestination(icon:Icon(Icons.point_of_sale),label:'বিক্রয়'),NavigationDestination(icon:Icon(Icons.account_balance_wallet_outlined),label:'বাকি'),NavigationDestination(icon:Icon(Icons.menu),label:'আরও') ]));
  }
}

class DashboardPage extends StatefulWidget {
  final ValueChanged<int> onNavigate;

  const DashboardPage({
    super.key,
    required this.onNavigate,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}
class _DashboardPageState extends State<DashboardPage>{ Map<String,double> data={}; int count=0; @override void initState(){super.initState();load();} Future<void> load()async{final d=await AppDb.instance.summary();final pdt=await AppDb.instance.products();if(mounted)setState((){data=d;count=pdt.length;});}
 @override Widget build(BuildContext context)=>RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xFF151515),borderRadius:BorderRadius.circular(20)),child:Row(children:[ClipRRect(borderRadius:BorderRadius.circular(12),child:Image.asset('assets/barakah_logo.png',width:88,height:88,fit:BoxFit.cover)),const SizedBox(width:14),const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('BARAKAH',style:TextStyle(color:Color(0xFFE3BD60),fontSize:22,fontWeight:FontWeight.w900,letterSpacing:2)),Text('SERVICE CENTRE',style:TextStyle(color:Colors.white,fontSize:11,letterSpacing:2)),SizedBox(height:8),Text('Business Manager',style:TextStyle(color:Colors.white70))]))])),const SizedBox(height:18),const Text('আজকের সারাংশ',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),const SizedBox(height:10),Wrap(spacing:10,runSpacing:10,children:[Metric(label:'আজকের বিক্রি',value:money.format(data['sales']??0),icon:Icons.shopping_cart_outlined),Metric(label:'আজকের জমা',value:money.format(data['paid']??0),icon:Icons.payments_outlined),Metric(label:'আজকের খরচ',value:money.format(data['expense']??0),icon:Icons.receipt_long),Metric(label:'মোট বাকি',value:money.format(data['allDue']??0),icon:Icons.pending_actions)]),const SizedBox(height:18),Card(elevation:0,child:ListTile(leading:const Icon(Icons.inventory_2,color:brand),title:const Text('পণ্যের ধরন'),trailing:Text('$count',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:18)))),const SizedBox(height:16),const Text('দ্রুত কাজ',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),const SizedBox(height:8),GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,childAspectRatio:2.6,mainAxisSpacing:8,crossAxisSpacing:8,children:[Quick(icon:Icons.add_box,label:'পণ্য যোগ',tap:()=>widget.onNavigate(1)),Quick(icon:Icons.point_of_sale,label:'নতুন বিক্রয়',tap:()=>widget.onNavigate(2)),Quick(icon:Icons.account_balance_wallet,label:'বাকি আদায়',tap:()=>widget.onNavigate(3)),Quick(icon:Icons.money_off,label:'খরচ যোগ',tap:()=>widget.onNavigate(4))]),const SizedBox(height:12),const Text('তথ্য এই ডিভাইসের SQLite ডেটাবেজে সংরক্ষিত হচ্ছে। ক্লাউড সিঙ্ক ও কর্মচারী লগইন পরবর্তী সংস্করণে যুক্ত হবে.',style:TextStyle(color:Colors.black54,fontSize:12))])); }
}
class Metric extends StatelessWidget{final String label,value;final IconData icon;const Metric({super.key,required this.label,required this.value,required this.icon});@override Widget build(BuildContext context)=>SizedBox(width:(MediaQuery.sizeOf(context).width-42)/2,child:Card(elevation:0,child:Padding(padding:const EdgeInsets.all(13),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:brand),const SizedBox(height:9),Text(value,style:const TextStyle(fontSize:17,fontWeight:FontWeight.bold)),Text(label,style:const TextStyle(color:Colors.black54,fontSize:12))]))));}
class Quick extends StatelessWidget{final IconData icon;final String label;final VoidCallback tap;const Quick({super.key,required this.icon,required this.label,required this.tap});@override Widget build(BuildContext context)=>Card(elevation:0,child:InkWell(onTap:tap,borderRadius:BorderRadius.circular(12),child:Padding(padding:const EdgeInsets.all(10),child:Row(children:[Icon(icon,color:brand),const SizedBox(width:8),Flexible(child:Text(label,style:const TextStyle(fontWeight:FontWeight.w600)))]))));}

class ProductsPage extends StatefulWidget{final VoidCallback onChanged;const ProductsPage({super.key,required this.onChanged});@override State<ProductsPage> createState()=>_ProductsPageState();}
class _ProductsPageState extends State<ProductsPage>{List<Map<String,Object?>> items=[];@override void initState(){super.initState();load();}Future<void>load()async{final x=await AppDb.instance.products();if(mounted)setState(()=>items=x);}Future<void>add()async{final ok=await showDialog<bool>(context:context,builder:(_)=>const ProductDialog());if(ok==true){await load();widget.onChanged();}}
@override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,floatingActionButton:FloatingActionButton.extended(onPressed:add,backgroundColor:brand,foregroundColor:Colors.white,icon:const Icon(Icons.add),label:const Text('পণ্য যোগ')),body:items.isEmpty?const Center(child:Text('এখনো কোনো পণ্য যোগ করা হয়নি')):ListView.builder(padding:const EdgeInsets.all(12),itemCount:items.length,itemBuilder:(c,i){final x=items[i];final stock=(x['stock'] as num).toDouble();return Card(elevation:0,child:ListTile(leading:CircleAvatar(backgroundColor:stock<=(x['low_stock'] as num).toDouble()?Colors.orange.shade100:const Color(0xFFE1F0EA),child:const Icon(Icons.inventory_2,color:brand)),title:Text('${x['name']}'),subtitle:Text('ক্রয়: ${money.format((x['cost'] as num).toDouble())}  •  বিক্রয়: ${money.format((x['price'] as num).toDouble())}\nস্টক: $stock ${x['sku']==''?'':'• SKU: ${x['sku']}'}'),isThreeLine:true,trailing:stock<=(x['low_stock'] as num).toDouble()?const Icon(Icons.warning_amber,color:Colors.orange):null));}));}
class ProductDialog extends StatefulWidget{const ProductDialog({super.key});@override State<ProductDialog>createState()=>_ProductDialogState();}
class _ProductDialogState extends State<ProductDialog>{final name=TextEditingController(),sku=TextEditingController(),cat=TextEditingController(),cost=TextEditingController(text:'0'),extra=TextEditingController(text:'0'),price=TextEditingController(text:'0'),stock=TextEditingController(text:'0'),low=TextEditingController(text:'2');bool busy=false;@override void dispose(){for(final c in [name,sku,cat,cost,extra,price,stock,low]){c.dispose();}super.dispose();}double n(TextEditingController c)=>double.tryParse(c.text.trim())??0;@override Widget build(BuildContext context)=>AlertDialog(title:const Text('নতুন পণ্য'),content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[field(name,'পণ্যের নাম *'),field(sku,'SKU / কোড'),field(cat,'ক্যাটাগরি'),field(cost,'কেনা দাম',number:true),field(extra,'প্রতি ইউনিট অন্যান্য খরচ',number:true),field(price,'বিক্রয়মূল্য *',number:true),field(stock,'প্রাথমিক স্টক',number:true),field(low,'কম স্টকের সতর্কতা',number:true)]))),actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('বাতিল')),FilledButton(onPressed:busy?null:()async{if(name.text.trim().isEmpty){return;}setState(()=>busy=true);await AppDb.instance.addProduct(name:name.text,sku:sku.text,category:cat.text,cost:n(cost),extra:n(extra),price:n(price),stock:n(stock),low:n(low));if(context.mounted)Navigator.pop(context,true);},child:const Text('সংরক্ষণ'))]);}
Widget field(TextEditingController c,String label,{bool number=false})=>Padding(padding:const EdgeInsets.only(bottom:9),child:TextField(controller:c,keyboardType:number?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder(),isDense:true)));}

class SalesPage extends StatefulWidget{final VoidCallback onChanged;const SalesPage({super.key,required this.onChanged});@override State<SalesPage>createState()=>_SalesPageState();}
class _SalesPageState extends State<SalesPage>{List<Map<String,Object?>> items=[];List<Map<String,Object?>> history=[];@override void initState(){super.initState();load();}Future<void>load()async{final a=await AppDb.instance.products();final b=await AppDb.instance.sales();if(mounted)setState((){items=a;history=b;});}Future<void>newSale()async{if(items.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('আগে পণ্য যোগ করুন')));return;}final ok=await showDialog<bool>(context:context,builder:(_)=>SaleDialog(products:items));if(ok==true){await load();widget.onChanged();}}
Future<Uint8List> receiptBytes(int id) async {
 final details=await AppDb.instance.saleDetails(id); if(details==null) throw Exception('Invoice not found');
 final sale=details['sale'] as Map<String,Object?>; final lines=details['items'] as List<Map<String,Object?>>;
 final doc=pw.Document();
 doc.addPage(pw.Page(build:(ctx)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
  pw.Center(child:pw.Text('BARAKAH SERVICE CENTRE',style:pw.TextStyle(fontSize:20,fontWeight:pw.FontWeight.bold))),
  pw.Center(child:pw.Text('SALES RECEIPT',style:const pw.TextStyle(fontSize:12))), pw.SizedBox(height:18),
  pw.Text('Invoice: ${sale['invoice']}'), pw.Text('Date: ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(sale['created_at'] as int))}'),
  pw.Text('Customer: ${sale['customer'] ?? 'Walk-in'}'), if('${sale['phone']}'.isNotEmpty) pw.Text('Phone: ${sale['phone']}'), pw.SizedBox(height:16),
  pw.Table(border:pw.TableBorder.all(width:0.5),children:[pw.TableRow(children:[pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('Item')),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('Qty')),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('Rate')),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('Total'))]),...lines.map((r)=>pw.TableRow(children:[pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('${r['product_name']}')),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text('${r['qty']}')),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text(money.format((r['unit_price'] as num).toDouble()))),pw.Padding(padding:const pw.EdgeInsets.all(5),child:pw.Text(money.format((r['line_total'] as num).toDouble())))]))]),
  pw.SizedBox(height:12),pw.Align(alignment:pw.Alignment.centerRight,child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.end,children:[pw.Text('Total: ${money.format((sale['total'] as num).toDouble())}'),pw.Text('Paid: ${money.format((sale['paid'] as num).toDouble())}'),pw.Text('Due: ${money.format((sale['due'] as num).toDouble())}',style:pw.TextStyle(fontWeight:pw.FontWeight.bold))])),pw.SizedBox(height:24),pw.Center(child:pw.Text('Thank you for your business!'))
 ])));
 return doc.save();
}
Future<void> makeReceipt(int id) async { try { final bytes=await receiptBytes(id); if(!mounted)return; showModalBottomSheet(context:context,builder:(ctx)=>SafeArea(child:Wrap(children:[ListTile(leading:const Icon(Icons.print),title:const Text('প্রিন্ট'),onTap:()async{Navigator.pop(ctx);await Printing.layoutPdf(onLayout:(_)=>bytes);}),ListTile(leading:const Icon(Icons.share),title:const Text('WhatsApp / অন্য অ্যাপে শেয়ার'),onTap:()async{Navigator.pop(ctx);final dir=await getTemporaryDirectory();final file=File('${dir.path}/Barakah_Receipt_$id.pdf');await file.writeAsBytes(bytes);await Share.shareXFiles([XFile(file.path)],text:'Barakah Service Centre receipt');})]))); } catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('রসিদ তৈরি করা যায়নি: $e')));} }
@override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,floatingActionButton:FloatingActionButton.extended(onPressed:newSale,backgroundColor:brand,foregroundColor:Colors.white,icon:const Icon(Icons.add_shopping_cart),label:const Text('নতুন বিক্রয়')),body:history.isEmpty?const Center(child:Text('এখনো কোনো বিক্রয় নেই')):ListView.builder(padding:const EdgeInsets.all(12),itemCount:history.length,itemBuilder:(c,i){final x=history[i];return Card(elevation:0,child:ListTile(leading:const CircleAvatar(child:Icon(Icons.receipt_long)),title:Text('${x['invoice']} • ${x['customer']??''}'),subtitle:Text('${dateText(x['created_at'] as int)}  •  ${x['method']}\nজমা ${money.format((x['paid'] as num).toDouble())} | বাকি ${money.format((x['due'] as num).toDouble())}'),isThreeLine:true,trailing:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text(money.format((x['total'] as num).toDouble()),style:const TextStyle(fontWeight:FontWeight.bold)),IconButton(tooltip:'রসিদ তৈরি / শেয়ার',visualDensity:VisualDensity.compact,onPressed:()=>makeReceipt(x['id'] as int),icon:const Icon(Icons.picture_as_pdf,color:brand))])));}));}

class SaleDialog extends StatefulWidget {
  final List<Map<String, Object?>> products;

  const SaleDialog({
    super.key,
    required this.products,
  });

  @override
  State<SaleDialog> createState() => _SaleDialogState();
}

class _SaleDialogState extends State<SaleDialog> {
  Map<String, Object?>? product;

  final qty = TextEditingController(text: '1');
  final price = TextEditingController();
  final customer = TextEditingController();
  final phone = TextEditingController();
  final paid = TextEditingController();

  String method = 'Cash';
  DateTime? dueDate;
  bool busy = false;

  double val(TextEditingController c) =>
      double.tryParse(c.text.trim()) ?? 0;

  double get total => val(qty) * val(price);

  @override
  void initState() {
    super.initState();

    if (widget.products.isNotEmpty) {
      product = widget.products.first;
      price.text = '${product!['price']}';
      paid.text = price.text;
    }
  }

  @override
  void dispose() {
    qty.dispose();
    price.dispose();
    customer.dispose();
    phone.dispose();
    paid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('নতুন বিক্রয়'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<Map<String, Object?>>(
                value: product,
                decoration: const InputDecoration(
                  labelText: 'পণ্য',
                  border: OutlineInputBorder(),
                ),
                items: widget.products.map((x) {
                  return DropdownMenuItem(
                    value: x,
                    child: Text(
                      '${x['name']} (স্টক ${x['stock']})',
                    ),
                  );
                }).toList(),
                onChanged: (v) {
                  setState(() {
                    product = v;
                    if (v != null) {
                      price.text = '${v['price']}';
                      paid.text = '${val(qty) * val(price)}';
                    }
                  });
                },
              ),

              const SizedBox(height: 10),

              rowField(qty, 'পরিমাণ'),
              rowField(price, 'প্রতি পিস বিক্রয়মূল্য'),
              field(customer, 'কাস্টমারের নাম'),
              field(phone, 'মোবাইল নম্বর'),

              const SizedBox(height: 10),

              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'মোট: ${money.format(total)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),

              const SizedBox(height: 8),

              rowField(paid, 'এখন জমা'),

              DropdownButtonFormField<String>(
                value: method,
                decoration: const InputDecoration(
                  labelText: 'পেমেন্ট মেথড',
                  border: OutlineInputBorder(),
                ),
                items: [
                  'Cash',
                  'bKash',
                  'Nagad',
                  'Bank',
                  'Card',
                  'Other',
                ].map((x) {
                  return DropdownMenuItem(
                    value: x,
                    child: Text(x),
                  );
                }).toList(),
                onChanged: (v) {
                  setState(() => method = v ?? 'Cash');
                },
              ),

              if (val(paid) < total)
                TextButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(
                        const Duration(days: 3650),
                      ),
                      initialDate: DateTime.now().add(
                        const Duration(days: 7),
                      ),
                    );

                    if (d != null) {
                      setState(() => dueDate = d);
                    }
                  },
                  icon: const Icon(Icons.alarm),
                  label: Text(
                    dueDate == null
                        ? 'বাকি দেওয়ার তারিখ নির্বাচন'
                        : 'বাকি দেওয়ার তারিখ: '
                          '${DateFormat('dd/MM/yyyy').format(dueDate!)}',
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('বাতিল'),
        ),

        FilledButton(
          onPressed: busy
              ? null
              : () async {
                  if (product == null ||
                      val(qty) <= 0 ||
                      val(price) < 0 ||
                      val(paid) < 0 ||
                      val(paid) > total) {
                    return;
                  }

                  if (val(paid) < total && dueDate == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'বাকির জন্য পরিশোধের তারিখ দিন',
                        ),
                      ),
                    );
                    return;
                  }

                  setState(() => busy = true);

                  try {
                    await AppDb.instance.createSale(
                      product: product!,
                      qty: val(qty),
                      price: val(price),
                      customer: customer.text,
                      phone: phone.text,
                      paid: val(paid),
                      method: method,
                      dueDate: dueDate?.millisecondsSinceEpoch,
                    );

                    if (context.mounted) {
                      Navigator.pop(context, true);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      setState(() => busy = false);

                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(e.toString())),
                      );
                    }
                  }
                },
          child: const Text('বিক্রয় সংরক্ষণ'),
        ),
      ],
    );
  }

  Widget field(TextEditingController c, String label) {
    return Padding(
      padding: const EdgeInsets.only(top: 9),
      child: TextField(
        controller: c,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget rowField(TextEditingController c, String label) {
    return Padding(
      padding: const EdgeInsets.only(top: 9),
      child: TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
        ),
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}


class DuesPage extends StatefulWidget {
  final VoidCallback onChanged;
  const DuesPage({super.key, required this.onChanged});

  @override
  State<DuesPage> createState() => _DuesPageState();
}

class _DuesPageState extends State<DuesPage> {
  List<Map<String, Object?>> dues = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final s = await AppDb.instance.sales();
    if (mounted) {
      setState(() {
        dues = s.where((x) => (x['due'] as num) > 0).toList();
      });
    }
  }

  Future<void> collect(Map<String, Object?> x) async {
    final amount = TextEditingController(text: '${x['due']}');
    String method = 'Cash';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          return AlertDialog(
            title: const Text('বাকি আদায়'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'বকেয়া: ${money.format((x['due'] as num).toDouble())}',
                ),
                TextField(
                  controller: amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'আদায়ের পরিমাণ',
                  ),
                ),
                DropdownButtonFormField<String>(
                  value: method,
                  items: ['Cash', 'bKash', 'Nagad', 'Bank', 'Card', 'Other']
                      .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(m),
                          ))
                      .toList(),
                  onChanged: (v) => setD(() => method = v ?? 'Cash'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('বাতিল'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('জমা করুন'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      try {
        await AppDb.instance.collectDue(
          x['id'] as int,
          double.parse(amount.text),
          method,
        );
        await load();
        widget.onChanged();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.toString())),
          );
        }
      }
    }

    amount.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return dues.isEmpty
        ? const Center(child: Text('কোনো বকেয়া নেই'))
        : ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: dues.length,
            itemBuilder: (c, i) {
              final x = dues[i];
              final dueDate = x['due_date'] as int?;
              final overdue = dueDate != null &&
                  dueDate < DateTime.now().millisecondsSinceEpoch;

              return Card(
                elevation: 0,
                child: ListTile(
                  leading: Icon(
                    overdue ? Icons.warning_amber : Icons.schedule,
                    color: overdue ? Colors.red : brand,
                  ),
                  title: Text(
                    '${x['customer'] ?? 'নাম নেই'} • '
                    '${money.format((x['due'] as num).toDouble())}',
                  ),
                  subtitle: Text(
                    '${x['invoice']} • '
                    '${dueDate == null ? 'তারিখ নেই' : dateText(dueDate)}'
                    '${overdue ? ' • মেয়াদ পেরিয়েছে' : ''}',
                  ),
                  trailing: TextButton(
                    onPressed: () => collect(x),
                    child: const Text('আদায়'),
                  ),
                ),
              );
            },
          );
  }
}

class MorePage extends StatefulWidget {
  final VoidCallback onChanged;
  const MorePage({super.key, required this.onChanged});

  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final x = await AppDb.instance.expenses();
    if (mounted) setState(() => rows = x);
  }

  Future<void> add() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const ExpenseDialog(),
    );

    if (ok == true) {
      await load();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          elevation: 0,
          child: ListTile(
            leading: const Icon(Icons.money_off, color: brand),
            title: const Text('খরচ ব্যবস্থাপনা'),
            subtitle: const Text('দোকানের দৈনন্দিন খরচ যোগ করুন'),
            trailing: FilledButton(
              onPressed: add,
              child: const Text('খরচ যোগ'),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(
            'সাম্প্রতিক খরচ',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'এখনো কোনো খরচ যোগ করা হয়নি',
              textAlign: TextAlign.center,
            ),
          )
        else
          ...rows.map(
            (x) => Card(
              elevation: 0,
              child: ListTile(
                title: Text('${x['title']}'),
                subtitle: Text(
                  '${x['category']} • ${dateText(x['created_at'] as int)}',
                ),
                trailing: Text(
                  money.format((x['amount'] as num).toDouble()),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          elevation: 0,
          child: const ListTile(
            leading: Icon(Icons.cloud_sync_outlined),
            title: Text('অনলাইন ব্যাকআপ ও সিঙ্ক'),
            subtitle: Text(
              'পরবর্তী সংস্করণে সার্ভার, লগইন ও ডিভাইস সিঙ্ক যুক্ত হবে।',
            ),
          ),
        ),
        Card(
          elevation: 0,
          child: const ListTile(
            leading: Icon(Icons.groups_outlined),
            title: Text('কর্মচারী ও অনুমতি'),
            subtitle: Text(
              'মালিক/কর্মচারী লগইন পরবর্তী সংস্করণে যুক্ত হবে।',
            ),
          ),
        ),
      ],
    );
  }
}

class ExpenseDialog extends StatefulWidget {
  const ExpenseDialog({super.key});

  @override
  State<ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<ExpenseDialog> {
  final title = TextEditingController();
  final amount = TextEditingController();
  final note = TextEditingController();

  String category = 'অন্যান্য';

  @override
  void dispose() {
    title.dispose();
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('নতুন খরচ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: title,
            decoration: const InputDecoration(
              labelText: 'খরচের বিবরণ',
            ),
          ),
          TextField(
            controller: amount,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'টাকার পরিমাণ',
            ),
          ),
          DropdownButtonFormField<String>(
            value: category,
            decoration: const InputDecoration(labelText: 'ক্যাটাগরি'),
            items: ['ভাড়া', 'বিদ্যুৎ বিল', 'বেতন', 'পরিবহন', 'খাবার', 'অন্যান্য']
                .map((x) => DropdownMenuItem(
                      value: x,
                      child: Text(x),
                    ))
                .toList(),
            onChanged: (v) => setState(() => category = v ?? 'অন্যান্য'),
          ),
          TextField(
            controller: note,
            decoration: const InputDecoration(
              labelText: 'নোট (ঐচ্ছিক)',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('বাতিল'),
        ),
        FilledButton(
          onPressed: () async {
            final a = double.tryParse(amount.text) ?? 0;

            if (title.text.trim().isEmpty || a <= 0) return;

            await AppDb.instance.addExpense(
              title.text,
              category,
              a,
              note.text,
            );

            if (context.mounted) {
              Navigator.pop(context, true);
            }
          },
          child: const Text('সংরক্ষণ'),
        ),
      ],
    );
  }
}
