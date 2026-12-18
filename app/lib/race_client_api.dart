import 'dart:convert';
import 'package:http/http.dart' as http;

/// Direct mobile adapters. TJK is canonical; third-party pages are opinions only.
class RaceClientApi {
  // Supply the Google AI Studio key here before a live Gemini request.
  // An APK-embedded key is extractable by anyone who downloads the APK.
  static const String geminiApiKey = 'PASTE_GEMINI_API_KEY_HERE';
  static const String geminiModel = 'gemini-2.5-flash';
  static const List<Map<String, String>> comparisonSources = [
    {'id':'puanli_bulten','name':'Puanlı Bülten','url':'https://puanlibulten.com/'},
    {'id':'beygir','name':'Beygir','url':'https://www.beygir.com/'},
    {'id':'hipodrom','name':'Hipodrom','url':'https://www.hipodrom.com/'},
    {'id':'altili_ganyan','name':'Altılı Ganyan','url':'https://www.altiliganyan.com/'},
    {'id':'bilyoner','name':'Bilyoner','url':'https://www.bilyoner.com/tjk/at-yarisi-tahminleri'},
    {'id':'tjk_bulten','name':'TJK Bülten','url':'https://tjkbulten.com/'},
  ];
  final http.Client client;
  RaceClientApi({http.Client? client}) : client = client ?? http.Client();

  String _clean(String s) => s.replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ').replaceAll('&#160;', ' ')
      .replaceAll('&amp;', '&').replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'").replaceAll('&apos;', "'")
      .replaceAll(RegExp(r'\\s+'), ' ').trim();
  Future<String> _get(String url, {Duration timeout = const Duration(seconds: 20)}) async {
    final response = await client.get(Uri.parse(url), headers: const {
      'Accept':'text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.8',
      'User-Agent':'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36',
      'Accept-Language':'tr-TR,tr;q=0.9',
      'Referer':'https://www.tjk.org/',
    }).timeout(timeout);
    if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}: $url');
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }
  Future<List<Map<String,dynamic>>> loadVenues(String isoDate) async {
    final p=isoDate.split('-'); final tr='${p[2]}/${p[1]}/${p[0]}';
    final url=Uri.https('www.tjk.org','/TR/YarisSever/Info/Data/GunlukYarisProgrami',{'QueryParameter_Tarih':tr}).toString();
    final html=await _get(url,timeout:const Duration(seconds:35));
    final found=<String,Map<String,dynamic>>{};
    final links=RegExp(r'<a\\b[^>]*href=["\x27]([^"\x27]+)["\x27][^>]*>([\\s\\S]*?)</a>',caseSensitive:false);
    for(final m in links.allMatches(html)){
      final href=m.group(1)!.replaceAll('&amp;','&');
      final uri=Uri.tryParse(Uri.parse('https://www.tjk.org').resolve(href).toString());
      if(uri==null) continue;
      final id=uri.queryParameters['SehirId'];
      final name=uri.queryParameters['SehirAdi']??_clean(m.group(2)!);
      if(id==null||id.isEmpty||name.isEmpty) continue;
      final q=Map<String,String>.from(uri.queryParameters)..['Era']='today'..['QueryParameter_Tarih']=tr;
      final meeting=uri.replace(queryParameters:q).toString();
      found[id]={'id':id,'name':name,'url':meeting};
    }
    if(found.isEmpty) throw Exception('TJK resmi günlük sayfasında yarış merkezi bağlantısı bulunamadı.');
    return found.values.toList();
  }
  int? _sixli(String s) {
    final n=s.toLowerCase().replaceAll('ı','i').replaceAll('ş','s');
    final m=RegExp(r'([12])\\s*\\.?\\s*(?:6\\s*[\\x27’]?\\s*li|altili)').firstMatch(n);
    if(m!=null) return int.parse(m.group(1)!);
    if(RegExp(r'ikinci\\s+(?:6\\s*[\\x27’]?\\s*li|altili)').hasMatch(n)) return 2;
    if(RegExp(r'birinci\\s+(?:6\\s*[\\x27’]?\\s*li|altili)').hasMatch(n)) return 1;
    if(RegExp(r'6\\s*[\\x27’]?\\s*li\\s*ganyan').hasMatch(n) && !n.contains('karma')) return 1;
    return null;
  }
  double? _num(String? s) {
    if(s==null) return null;
    final m=RegExp(r'-?\\d+(?:[,.]\\d+)?').firstMatch(s);
    return m==null?null:double.tryParse(m.group(0)!.replaceAll(',','.'));
  }
  Future<List<Map<String,dynamic>>> loadRaces(String venueUrl) async {
    final html=await _get(venueUrl,timeout:const Duration(seconds:35));
    final races=<Map<String,dynamic>>[];
    final tables=RegExp(r'<table\\b[\\s\\S]*?</table>',caseSensitive:false);
    final headings=RegExp(r'<h3\\b[^>]*class=["\x27][^"\x27]*race-no[^"\x27]*["\x27][^>]*>([\\s\\S]*?)</h3>',caseSensitive:false).allMatches(html).toList();
    for(final table in tables.allMatches(html)){
      final start=table.start;
      final prior=headings.where((h)=>h.start<start).toList();
      if(prior.isEmpty) continue;
      final heading=_clean(prior.last.group(1)!);
      final nm=RegExp(r'(\\d{1,2})\\s*\\.?\\s*koşu',caseSensitive:false).firstMatch(heading);
      if(nm==null) continue;
      final number=int.parse(nm.group(1)!);
      final next=headings.where((h)=>h.start>start).firstOrNull;
      final section=html.substring(prior.last.start,next?.start??(start+table.group(0)!.length));
      final sixli=_sixli(_clean(section));
      final cfg=RegExp(r'<h3\\b[^>]*class=["\x27][^"\x27]*race-config[^"\x27]*["\x27][^>]*>([\\s\\S]*?)</h3>',caseSensitive:false).allMatches(section).toList();
      final title=cfg.isEmpty?'Koşu $number':_clean(cfg.last.group(1)!);
      final runners=<Map<String,dynamic>>[];
      for(final row in RegExp(r'<tr\\b[^>]*>([\\s\\S]*?)</tr>',caseSensitive:false).allMatches(table.group(0)!)){
        final cells=RegExp(r'<td\\b[^>]*>([\\s\\S]*?)</td>',caseSensitive:false).allMatches(row.group(1)!).toList();
        final values=<String,String>{};
        for(final c in cells){
          final raw=c.group(0)!;
          final key=RegExp(r'gunluk-GunlukYarisProgrami-([A-Za-z0-9]+)').firstMatch(raw)?.group(1);
          if(key!=null) values[key]=_clean(c.group(1)!);
        }
        final hn=RegExp(r'^\\s*(\\d{1,2})').firstMatch(values['SiraId']??'');
        final name=(values['AtAdi']??'').replaceAll(RegExp(r'\\s*\\(\\d+\\)\\s*'),' ').trim();
        if(hn==null||name.length<2) continue;
        runners.add({'number':int.parse(hn.group(1)!),'name':name,'jockey':values['JokeAdi'],
          'weight':values['Kilo'],'draw':values['StartId'],'recentForm':values['Son6Yaris'],
          'handicap':_num(values['Hc']),'agf':_num(values['AGFORAN']),'odds':_num(values['Gny']),
          'raw':values.values.toList()});
      }
      if(runners.isEmpty) continue;
      races.add({'number':number,'title':title,'time':RegExp(r'\\b(?:[01]?\\d|2[0-3])[:.]\\d{2}\\b').firstMatch(heading)?.group(0),
        'sixliNumber':sixli,'runners':runners});
    }
    final byNumber=<int,Map<String,dynamic>>{};
    for(final r in races) byNumber[r['number'] as int]=r;
    final sorted=byNumber.values.toList()..sort((a,b)=>(a['number'] as int).compareTo(b['number'] as int));
    // TJK sometimes repeats the unnumbered marker for pool two.
    final starts=sorted.where((r)=>r['sixliNumber']==1).toList();
    if(!sorted.any((r)=>r['sixliNumber']==2)&&starts.length>1) starts[1]['sixliNumber']=2;
    return sorted;
  }
  List<Map<String,dynamic>> pools(List<Map<String,dynamic>> races) {
    final out=<Map<String,dynamic>>[];
    for(final n in [1,2]){
      final first=n==1?1:7;
      final six=races.where((r)=>(r['number'] as int)>=first&&(r['number'] as int)<first+6).toList()
        ..sort((a,b)=>(a['number'] as int).compareTo(b['number'] as int));
      if(six.length==6&&six.asMap().entries.every((e)=>e.value['number']==first+e.key&&
          e.value['sixliNumber']==n&&(e.value['runners'] as List).isNotEmpty)){
        out.add({'sixliNumber':n,'races':six});
      }
    }
    return out;
  }
  Future<List<Map<String,dynamic>>> research(String date,String venue,List<Map<String,dynamic>> races) async {
    final names=races.expand((r)=>(r['runners'] as List).map((h)=>h['name'].toString())).toSet();
    return Future.wait(comparisonSources.map((s) async {
      try{
        final body=await _get(s['url']!,timeout:const Duration(seconds:9));
        final text=_clean(body).toLowerCase();
        final p=date.split('-'); final dateText='${p[2]}.${p[1]}.${p[0]}';
        final matched=names.where((n)=>text.contains(n.toLowerCase())).length;
        final ok=text.contains(dateText)&&text.contains(venue.toLowerCase())&&matched>=2;
        return {...s,'status':ok?'read':'stale_or_unmatched','excerpt':ok?_clean(body).substring(0,_clean(body).length.clamp(0,5000)):'','matchedHorseCount':matched};
      }catch(e){return {...s,'status':'unavailable','error':e.toString()};}
    }));
  }
  Future<Map<String,dynamic>> gemini(String prompt) async {
    if(geminiApiKey=='PASTE_GEMINI_API_KEY_HERE'||geminiApiKey.trim().isEmpty) {
      throw Exception('Gemini API anahtarı RaceClientApi.geminiApiKey alanına eklenmemiş.');
    }
    final uri=Uri.https('generativelanguage.googleapis.com','/v1beta/models/$geminiModel:generateContent',{'key':geminiApiKey});
    final response=await client.post(uri,headers:{'Content-Type':'application/json'},body:jsonEncode({
      'contents':[{'role':'user','parts':[{'text':prompt}]}],
      'generationConfig':{'temperature':0,'responseMimeType':'application/json'}
    })).timeout(const Duration(seconds:45));
    if(response.statusCode!=200) throw Exception('Gemini HTTP ${response.statusCode}: ${response.body}');
    final data=jsonDecode(response.body) as Map<String,dynamic>;
    final parts=data['candidates']?[0]?['content']?['parts'] as List? ?? [];
    final raw=parts.map((p)=>p['text']??'').join();
    return jsonDecode(raw) as Map<String,dynamic>;
  }
}
extension _FirstOrNull<T> on Iterable<T>{T? get firstOrNull=>isEmpty?null:first;}
