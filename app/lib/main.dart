import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
const navy = Color(0xFF101827), panel = Color(0xFF1B2638), gold = Color(0xFFE0B45B);
void main() => runApp(const AltılıApp());
class AltılıApp extends StatelessWidget {
 const AltılıApp({super.key});
 @override Widget build(BuildContext context) => MaterialApp(debugShowCheckedModeBanner:false,title:'ALTILI GANYAN BUL',theme:ThemeData.dark().copyWith(scaffoldBackgroundColor:navy,colorScheme:const ColorScheme.dark(primary:gold,surface:panel)),home:const CouponPage());
}
class CouponPage extends StatefulWidget { const CouponPage({super.key}); @override State<CouponPage> createState()=>_CouponPageState(); }
class _CouponPageState extends State<CouponPage> {
 final budgetController=TextEditingController(text:'200'); final counts=List<int>.filled(6,1);
 String status='Gerçek yarış verisi bağlantısı bekleniyor.'; bool loading=false; static const unitStake=1.0;
 int get combinations=>counts.fold(1,(a,b)=>a*b); double get total=>combinations*unitStake;
 bool get validBudget { final b=double.tryParse(budgetController.text.replaceAll(',','.')); return b!=null&&b>=unitStake&&total<=b; }
 void changeCount(int i,int v){setState((){counts[i]=v;if(!validBudget){counts[i]=1;status='Bu seçim bütçeyi aşıyor. Daha az at seç.';}});}
 Future<void> generate() async {
 final b=double.tryParse(budgetController.text.replaceAll(',','.')); if(b==null||b<=0||!validBudget){setState(()=>status='Geçerli bütçe gir. Kupon toplamı bütçeyi aşamaz.');return;}
 setState((){loading=true;status='Veri kaynağı kontrol ediliyor…';});
 try { final r=await http.get(Uri.parse('https://YOUR-WORKER.workers.dev/api/status')).timeout(const Duration(seconds:8)); final d=jsonDecode(r.body) as Map<String,dynamic>; setState(()=>status=d['providerConfigured']==true?'Veri kaynağı hazır. Yarış seçimi ve tahmin servisi sıradaki adım.':'Canlı TJK veri sağlayıcısı henüz bağlanmadı. Gerçek kupon üretimi kapalı.'); }
 catch(_){setState(()=>status='Sunucu henüz kurulmadı. Canlı tahmin gösterilmiyor.');} finally{setState(()=>loading=false);}
 }
 @override void dispose(){budgetController.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(backgroundColor:navy,centerTitle:true,elevation:0,title:const Column(children:[Text('ALTILI GANYAN BUL',style:TextStyle(color:gold,fontWeight:FontWeight.w900,letterSpacing:1.2)),Text('VERİ ODAKLI KUPON ANALİZİ',style:TextStyle(fontSize:10,color:Colors.white70,letterSpacing:1.4))])),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
 Container(height:112,decoration:BoxDecoration(borderRadius:BorderRadius.circular(16),gradient:const LinearGradient(colors:[Color(0xFF26364B),Color(0xFF111B2A)])),child:const Center(child:Icon(Icons.sports_motorsports,size:68,color:gold))),
 const SizedBox(height:18),const Text('Kupon bütçesi (₺)',style:TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:8),
 TextField(controller:budgetController,keyboardType:const TextInputType.numberWithOptions(decimal:true),onChanged:(_)=>setState((){}),decoration:const InputDecoration(hintText:'Örn. 200')),
 const SizedBox(height:18),const Text('Altılı ayakları',style:TextStyle(fontSize:17,color:gold,fontWeight:FontWeight.bold)),const SizedBox(height:8),
 ...List.generate(6,(i)=>Card(color:panel,child:Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:7),child:Row(children:[Expanded(child:Text('${i+1}. Ayak',style:const TextStyle(fontWeight:FontWeight.w600))),IconButton(onPressed:counts[i]>1?()=>changeCount(i,counts[i]-1):null,icon:const Icon(Icons.remove_circle_outline)),Text('${counts[i]} at',style:const TextStyle(color:gold)),IconButton(onPressed:()=>changeCount(i,counts[i]+1),icon:const Icon(Icons.add_circle_outline,color:gold))])))),
 const SizedBox(height:12),Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(14)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_line('Kombinasyon','$combinations'),_line('Birim kolon','₺${unitStake.toStringAsFixed(2)}'),const Divider(color:Colors.white24),_line('Toplam tutar','₺${total.toStringAsFixed(2)}',highlight:true),if(!validBudget)const Padding(padding:EdgeInsets.only(top:8),child:Text('Bütçe sınırı aşıldı veya bütçe geçersiz.',style:TextStyle(color:Colors.orangeAccent)))])),
 const SizedBox(height:16),SizedBox(height:52,child:ElevatedButton.icon(onPressed:loading?null:generate,icon:loading?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.auto_awesome),label:const Text('AI KUPON ANALİZİ'),style:ElevatedButton.styleFrom(backgroundColor:gold,foregroundColor:navy,textStyle:const TextStyle(fontWeight:FontWeight.w900)))),
 const SizedBox(height:12),Text(status,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:12)),const SizedBox(height:12),const Text('Not: Tahminler kesin sonuç veya kazanç garantisi değildir. Canlı veri bağlantısı kurulmadan gerçek at/odds tahmini gösterilmez.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white38,fontSize:11))
 ])));
 }
 Widget _line(String l,String v,{bool highlight=false})=>Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text(l,style:TextStyle(color:highlight?gold:Colors.white70)),Text(v,style:TextStyle(fontWeight:FontWeight.bold,color:highlight?gold:Colors.white,fontSize:highlight?18:14))]));
}