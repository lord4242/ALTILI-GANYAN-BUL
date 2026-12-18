import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

/// TJK is read directly by the Android/iOS client. No intermediary backend,
/// Worker endpoint, or database binding is used.
class DirectRaceApi {
  DirectRaceApi({http.Client? client, String? geminiApiKey})
      : _client = client ?? http.Client(),
        _geminiKey = geminiApiKey ?? const String.fromEnvironment('GEMINI_API_KEY');

  final http.Client _client;
  final String _geminiKey;
  bool get hasGeminiKey => _geminiKey.isNotEmpty;
  static const String _geminiModel =
      String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-2.5-flash');

  Map<String, String> get _headers => const {
    'Accept': 'text/html,application/xhtml+xml,application/json',
    'Accept-Language': 'tr-TR,tr;q=0.9,en;q=0.7',
    'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36',
    'Referer': 'https://www.tjk.org/',
  };

  String _tjkDate(String isoDate) {
    final p = isoDate.split('-');
    if (p.length != 3) throw FormatException('Geçersiz tarih: $isoDate');
    return '${p[2]}/${p[1]}/${p[0]}';
  }

  final Map<String, ({String body, DateTime expiresAt})> _tjkCache = {};
  Future<void> _tjkQueue = Future<void>.value();
  DateTime _nextTjkRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<String> _getTjk(Uri uri) async {
    final key = uri.toString();
    final cached = _tjkCache[key];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.body;
    }

    final previous = _tjkQueue;
    final release = Completer<void>();
    _tjkQueue = release.future;
    await previous;
    try {
      final wait = _nextTjkRequestAt.difference(DateTime.now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);

      for (var attempt = 0; attempt < 3; attempt++) {
        final response = await _client.get(uri, headers: _headers)
            .timeout(const Duration(seconds: 30));
        if (response.statusCode == 200) {
          if (response.bodyBytes.isEmpty) throw Exception('TJK boş yanıt verdi.');
          final body = utf8.decode(response.bodyBytes, allowMalformed: true);
          _tjkCache[key] = (body: body, expiresAt: DateTime.now().add(const Duration(minutes: 2)));
          _nextTjkRequestAt = DateTime.now().add(const Duration(seconds: 2));
          return body;
        }

        if (response.statusCode == 429 || response.statusCode == 503) {
          final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
          final seconds = retryAfter != null
              ? retryAfter.clamp(2, 60)
              : (2 << attempt);
          _nextTjkRequestAt = DateTime.now().add(Duration(seconds: seconds));
          if (attempt < 2) {
            await Future<void>.delayed(Duration(seconds: seconds));
            continue;
          }
          throw Exception('TJK isteği HTTP ${response.statusCode} ile sınırlandı. TJK erişimi geçici olarak reddediyor; biraz sonra yeniden deneyin.');
        }
        throw Exception('TJK doğrudan isteği başarısız: HTTP ${response.statusCode}');
      }
      throw Exception('TJK yanıtı alınamadı.');
    } finally {
      release.complete();
    }
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final uri = Uri.https('www.tjk.org',
      '/TR/YarisSever/Info/Data/GunlukYarisProgrami',
      {'QueryParameter_Tarih': _tjkDate(isoDate)});
    final html = await _getTjk(uri);
    final document = html_parser.parse(html);
    final found = <String, Map<String, dynamic>>{};
    for (final anchor in document.querySelectorAll('a[href]')) {
      final href = anchor.attributes['href'];
      if (href == null || href.isEmpty) continue;
      final link = Uri.tryParse(href);
      if (link == null) continue;
      final resolved = uri.resolveUri(link);
      final id = resolved.queryParameters['SehirId'];
      final name = resolved.queryParameters['SehirAdi']?.trim().isNotEmpty == true
          ? resolved.queryParameters['SehirAdi']!.trim()
          : anchor.text.trim();
      if (id == null || id.isEmpty || name.isEmpty) continue;
      final query = Map<String, String>.from(resolved.queryParameters)
        ..['Era'] = 'today'
        ..['QueryParameter_Tarih'] = _tjkDate(isoDate);
      final meetingUri = resolved.replace(queryParameters: query);
      found[id] = {'id': id, 'name': name, 'url': meetingUri.toString()};
    }
    if (found.isEmpty) {
      throw Exception('TJK günlük programından tarihli yarış merkezi listesi ayrıştırılamadı.');
    }
    return found.values.toList();
  }

  Future<Map<String, dynamic>> fetchMeeting(
    String isoDate, Map<String, dynamic> venue,
  ) async {
    final rawUrl = venue['url']?.toString();
    final id = venue['id']?.toString();
    if (rawUrl == null || id == null || id.isEmpty) {
      throw Exception('TJK yarış merkezi bağlantısı/kimliği eksik.');
    }
    var uri = Uri.parse(rawUrl);
    uri = uri.replace(queryParameters: {
      ...uri.queryParameters,
      'SehirId': id,
      'QueryParameter_Tarih': _tjkDate(isoDate),
      'Era': 'today',
    });
    final html = await _getTjk(uri);
    final document = html_parser.parse(html);
    final races = <Map<String, dynamic>>[];
    final tables = document.querySelectorAll('table');
    for (final table in tables) {
      final cells = table.querySelectorAll('td');
      final hasHorseCells = cells.any((e) => e.classes.any((c) => c.contains('AtAdi')));
      final hasNumberCells = cells.any((e) => e.classes.any((c) => c.contains('SiraId')));
      if (!hasHorseCells || !hasNumberCells) continue;
      final tableText = table.parent?.parent?.text ?? table.parent?.text ?? table.text;
      final heading = table.parent?.parent?.parent?.text ?? tableText;
      final raceNumber = _raceNumber(heading + ' ' + tableText);
      if (raceNumber == null) continue;
      final runners = <Map<String, dynamic>>[];
      final rows = table.querySelectorAll('tr');
      for (final row in rows) {
        final tds = row.querySelectorAll('td');
        String value(String key) {
          for (final td in tds) {
            final markup = td.outerHtml;
            if (markup.contains('gunluk-GunlukYarisProgrami-$key')) return td.text.trim();
          }
          return '';
        }
        final numberMatch = RegExp(r'^\s*(\d{1,2})').firstMatch(value('SiraId'));
        final number = int.tryParse(numberMatch?.group(1) ?? '');
        var name = value('AtAdi').replaceAll(RegExp(r'\s*\(\d+\)\s*'), ' ').trim();
        name = name.replaceAll(RegExp(r'\s+(KG|DB|SK|GKR|OG|AP|YP|TS)\b.*$', caseSensitive: false), '').trim();
        if (number == null || number < 1 || name.length < 2) continue;
        double? numeric(String key) {
          final raw = value(key).replaceAll(',', '.');
          final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(raw);
          return match == null ? null : double.tryParse(match.group(0)!);
        }
        runners.add({
          'number': number, 'name': name,
          'jockey': value('JokeAdi').isEmpty ? null : value('JokeAdi'),
          'weight': value('Kilo').isEmpty ? null : value('Kilo'),
          'draw': value('StartId').isEmpty ? null : value('StartId'),
          'recentForm': value('Son6Yaris').isEmpty ? null : value('Son6Yaris'),
          'handicap': numeric('Hc'), 'agf': numeric('AGFORAN'),
          'odds': numeric('Gny'),
        });
      }
      if (runners.isEmpty) continue;
      final text = (table.parent?.parent?.text ?? table.text).toLowerCase();
      final pool = _sixliNumber(text);
      races.add({
        'number': raceNumber, 'title': 'Koşu $raceNumber',
        'time': RegExp(r'\b(?:[01]?\d|2[0-3])[:.]\d{2}\b').firstMatch(heading)?.group(0),
        'runners': runners,
        if (pool != null) 'sixliNumber': pool,
      });
    }
    final unique = <int, Map<String, dynamic>>{};
    for (final race in races) {
      final number = race['number'] as int;
      unique.putIfAbsent(number, () => race);
    }
    final ordered = unique.values.toList()..sort((a,b)=>(a['number'] as int).compareTo(b['number'] as int));
    if (ordered.isEmpty) {
      throw Exception('TJK sayfası açıldı ancak resmi koşu/at tabloları ayrıştırılamadı.');
    }
    if (ordered.any((r) => (r['runners'] as List).isEmpty)) {
      throw Exception('TJK programında eksik at listesi bulundu; veri kullanılmadı.');
    }
    final pools = <Map<String, dynamic>>[];
    for (final start in ordered) {
      final poolNumber = start['sixliNumber'] as int?;
      if (poolNumber == null) continue;
      final startNo = start['number'] as int;
      final six = ordered.where((r) => (r['number'] as int) >= startNo && (r['number'] as int) < startNo + 6).toList();
      if (six.length != 6 || six.any((r) => (r['runners'] as List).isEmpty)) continue;
      pools.add({'sixliNumber': poolNumber, 'races': six});
    }
    final runnerCount = ordered.fold<int>(0, (sum, race) => sum + (race['runners'] as List).length);
    return {'races': ordered, 'sixliPools': pools, 'runnerCount': runnerCount};
  }

  int? _raceNumber(String text) {
    final match = RegExp(r'(\d{1,2})\s*\.?\s*Koşu', caseSensitive: false).firstMatch(text);
    return int.tryParse(match?.group(1) ?? '');
  }

  int? _sixliNumber(String text) {
    if (RegExp(r'karma\s+6\s*[’' + "'" + r']?lı\s+ganyan').hasMatch(text)) return null;
    final match = RegExp(r'([12])\s*\.?\s*(?:6\s*[’' + "'" + r']?lı|altılı)(?:\s+ganyan)?').firstMatch(text);
    if (match != null) return int.tryParse(match.group(1)!);
    if (text.contains('birinci 6') || text.contains('birinci altılı')) return 1;
    if (text.contains('ikinci 6') || text.contains('ikinci altılı')) return 2;
    if (text.contains('6\'lı ganyan') || text.contains('6’lı ganyan')) return 1;
    return null;
  }

  static const List<Map<String, String>> comparisonSources = [
    {'id':'ganyan_canavari','name':'Ganyan Canavarı','url':'https://www.ganyancanavari.com.tr/mobile/yaris-programi.html'},
    {'id':'yenibeygir','name':'Yenibeygir','url':'https://yenibeygir.com/'},
    {'id':'fanatik_hipodrom','name':'Fanatik Hipodrom','url':'https://www.fanatik.com.tr/at-yarisi'},
    {'id':'puanli_altili_bulten','name':'Puanlı Altılı Bülten','url':'https://bayganyan.com/puanli-bulten'},
    {'id':'ebayi','name':'eBayi','url':'https://ebayi.org/'},
    {'id':'istinye_ganyan','name':'İstinye Ganyan','url':'https://istinyeganyan.com/ganyan/tahminler/'},
    {'id':'altili_ganyan','name':'Altılı Ganyan','url':'https://www.altiliganyan.com/'},
    {'id':'hipodrom_hazir_kuponlar','name':'Hipodrom Hazır Kuponlar','url':'https://www.hipodrom.com/'},
  ];

  Future<List<Map<String, dynamic>>> fetchComparisonSources({
    required String date, required String venue,
    required List<Map<String, dynamic>> races,
  }) async {
    final parts = date.split('-');
    final dateText = '${parts[2]}.${parts[1]}.${parts[0]}';
    const monthNames = <String>[
      'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
      'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
    ];
    final month = int.tryParse(parts[1]);
    final yenibeygirDate = month != null && month >= 1 && month <= 12
        ? '${int.parse(parts[2])} ${monthNames[month - 1]} ${parts[0]}'
        : dateText;
    final names = races.expand((race) => (race['runners'] as List)
      .map((runner) => (runner as Map)['name'].toString())).toSet();
    final results = await Future.wait(comparisonSources.map((source) async {
      final timer = Stopwatch()..start();
      try {
        final response = await _client.get(Uri.parse(source['url']!), headers: _headers)
          .timeout(const Duration(seconds: 12));
        timer.stop();
        if (response.statusCode != 200) {
          return {...source, 'status':'unavailable', 'httpStatus':response.statusCode,
            'latencyMs':timer.elapsedMilliseconds, 'parsedCount':0,
            'error':'HTTP ${response.statusCode}'};
        }
        final html = utf8.decode(response.bodyBytes, allowMalformed: true);
        final document = html_parser.parse(html);
        document.querySelectorAll('script,style,noscript').forEach((e) => e.remove());
        final text = document.body?.text.replaceAll(RegExp(r'\\s+'), ' ').trim() ?? '';
        final normalized = text.toLowerCase();
        final matched = names.where((name) => normalized.contains(name.toLowerCase())).length;
        final isYenibeygir = source['id'] == 'yenibeygir';
        final pageDate = isYenibeygir ? yenibeygirDate : dateText;
        final dateMatched = normalized.contains(pageDate.toLowerCase());
        final venueMatched = normalized.contains(venue.toLowerCase());
        final verified = dateMatched && venueMatched && matched >= 2;
        final excerptLimit = source['id'] == 'yenibeygir' ||
                source['id'] == 'ganyan_canavari' ? 10000 : 6000;
        final excerpt = text.length > excerptLimit ? text.substring(0, excerptLimit) : text;
        final hasReadableData = excerpt.length >= 80;
        final result = <String, dynamic>{...source,
          'status': verified ? 'verified' : (hasReadableData ? 'unverified' : 'no_readable_data'),
          'httpStatus':response.statusCode,
          'latencyMs':timer.elapsedMilliseconds,
          'parsedCount':matched,
          'dateMatched': dateMatched,
          'venueMatched': venueMatched,
          'matchedHorseCount': matched,
          'excerpt': excerpt,
          if (!verified) 'warning':'İçerik Gemini’ye gönderildi; tarih, hipodrom ve at eşleşmesi tam doğrulanmadı.'};
        print('[race-source] ${source['id']} status=${result['status']} latency_ms=${timer.elapsedMilliseconds} parsed_count=$matched chars=${excerpt.length}');
        return result;
      } catch (error) {
        timer.stop();
        final result = <String, dynamic>{...source, 'status':'unavailable',
          'latencyMs':timer.elapsedMilliseconds, 'parsedCount':0, 'error':error.toString()};
        print('[race-source] ${source['id']} status=unavailable latency_ms=${timer.elapsedMilliseconds} parsed_count=0 error=$error');
        return result;
      }
    }));
    return results;
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
    required List<Map<String, dynamic>> research,
    required double maxBudgetTL,
  }) async {
    if (!hasGeminiKey) {
      throw Exception('Gemini API anahtarı APK derlemesine eklenmemiş (GEMINI_API_KEY).');
    }
    if (!maxBudgetTL.isFinite || maxBudgetTL <= 0) {
      throw Exception('Azami bütçe geçerli ve sıfırdan büyük olmalı.');
    }
    if (races.length != 6) {
      throw Exception('Gemini isteği için tam altı doğrulanmış ayak gerekli.');
    }
    final firstRaceNumber = races.first['number'] as int;
    for (var i = 0; i < races.length; i++) {
      final expected = firstRaceNumber + i;
      if ((races[i]['number'] as int) != expected ||
          (races[i]['runners'] as List).isEmpty) {
        throw Exception('Altı ayak sıralaması veya at listesi doğrulanamadı.');
      }
    }
    final verifiedSources = research.where((source) => source['status'] == 'verified').length;
    final readableSources = research.where((source) =>
        source['status'] == 'verified' || source['status'] == 'unverified').length;
    if (verifiedSources == 0 || readableSources == 0) {
      throw Exception('Kaynak verisi eksik: 8 karşılaştırma sitesinden en az biri tarih, hipodrom ve at bilgileriyle doğrulanmadan Gemini kupon üretemez.');
    }
    final allowed = races.map((race) => (race['runners'] as List)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Uygulamada doğrulanmış yarış programındaki at listesini esas al. Yenibeygir bültenini ek analiz kaynağı olarak kullan; at numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Azami kupon bütçesi: $maxBudgetTL TL. Her kombinasyon 1 TL kabul edilir; seçilen at adetlerinin çarpımı bu bütçeyi kesinlikle aşmamalı.
Favorileri ve sürprizleri birlikte değerlendir; bütçeye sığan en dengeli dağılımı yap.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular: ${jsonEncode(races)}\nSekiz web kaynağının tamamından alınan sayfa içerikleri ve doğrulama durumları: ${jsonEncode(research)}
Tüm kaynakları ayrı ayrı incele. Yalnızca status=verified olan kaynakların bugünkü tarih/hipodrom/at bilgilerini doğrulanmış kabul et. status=unverified içerikleri ek görüş/istatistik olarak değerlendir; güncel yarış verisi olduklarını varsayma. status=no_readable_data veya unavailable kaynaklardan veri uydurma. Hangi kaynağın hangi bilgiyi desteklediğini gerekçende belirt.
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
    print('[gemini] prompt_chars=${prompt.length} verified_sources=$verifiedSources readable_sources=$readableSources total_sources=${research.length}');
    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$_geminiModel:generateContent', {'key': _geminiKey});
    final response = await _client
        .post(uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'role': 'user', 'parts': [{'text': prompt}]}
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              }
            }))
        .timeout(const Duration(seconds: 70));
    if (response.statusCode != 200) {
      throw Exception('Gemini API HTTP ${response.statusCode}: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final finishReason = (((decoded['candidates'] as List?)?.first as Map?)?['finishReason'])?.toString() ?? 'unknown';
    print('[gemini] http_status=${response.statusCode} finish_reason=$finishReason');
    final text = (((decoded['candidates'] as List?)?.first as Map?)?['content'] as Map?)?['parts'];
    if (text is! List || text.isEmpty || text.first['text'] is! String) {
      throw Exception('Gemini yanıtında JSON metni bulunamadı.');
    }
    final parsed = jsonDecode(text.first['text'] as String) as Map<String, dynamic>;
    final picks = parsed['picks'];
    if (picks is! List || picks.length != 6) {
      throw Exception('Gemini tam altı ayak döndürmedi.');
    }
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < 6; i++) {
      final pick = Map<String, dynamic>.from(picks[i] as Map);
      if (pick['raceNumber'] != races[i]['number']) {
        throw Exception('${i + 1}. ayakta koşu numarası uyuşmuyor.');
      }
      final numbers = pick['horseNumbers'];
      if (numbers is! List || numbers.isEmpty) {
        throw Exception('${i + 1}. ayak için gerçek veriye dayalı seçim yok.');
      }
      final verified = <int>{};
      for (final value in numbers) {
        if (value is! num || value.toInt() != value ||
            !allowed[i].contains(value.toInt())) {
          throw Exception('${i + 1}. ayakta TJK listesinde olmayan at numarası reddedildi.');
        }
        verified.add(value.toInt());
      }
      result.add({
        'raceNumber': races[i]['number'],
        'horses': verified.map((n) => {'number': n}).toList(),
        'reason': pick['reason']?.toString() ?? '',
      });
    }
    final combinations = result.fold<int>(1, (count, leg) =>
        count * (leg['horses'] as List).length);
    if (combinations > maxBudgetTL) {
      throw Exception('Gemini kuponu bütçeyi aşıyor: $combinations TL / $maxBudgetTL TL.');
    }
    return result;
  }


  void close() => _client.close();
}
