import 'dart:async';
import 'dart:convert';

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

  // Cloudflare Worker is retained only as a transport gateway to official TJK data.
  // It is not a race-data source; every returned race card must identify TJK.
  static const String _workerBaseUrl =
      'https://altili-ganyan-bul.iselbisecim.workers.dev';

  Future<Map<String, dynamic>> _workerGet(
    Map<String, String> query,
  ) async {
    final uri = Uri.parse('$_workerBaseUrl/api/races')
        .replace(queryParameters: query);
    final response = await _client.get(uri, headers: const {
      'Accept': 'application/json',
      'User-Agent': 'ALTILI-GANYAN-BUL/Android',
    }).timeout(const Duration(seconds: 50));
    if (response.statusCode != 200) {
      final detail = utf8.decode(response.bodyBytes, allowMalformed: true);
      throw Exception('TJK_WORKER_UNAVAILABLE: HTTP ${response.statusCode}'
          '${detail.trim().isEmpty ? '' : ' — ${detail.trim().substring(0, detail.trim().length > 180 ? 180 : detail.trim().length)}'}');
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw Exception('CLOUDFLARE_INVALID_RESPONSE: Sunucu geçerli JSON döndürmedi.');
    }
    if (data['ok'] != true) {
      final message = data['message']?.toString() ??
          data['error']?.toString() ??
          'Worker isteği reddetti.';
      throw Exception('TJK_WORKER_UNAVAILABLE: $message');
    }
    if (data['source'] != null && data['source'] != 'TJK') {
      throw Exception('TJK_SOURCE_MISMATCH: Beklenen resmi TJK verisi alınamadı.');
    }
    return data;
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final data = await _workerGet({'date': isoDate});
    final raw = data['venues'];
    if (raw is! List || raw.isEmpty) {
      throw Exception('TJK_PROGRAM_EMPTY: Worker bu tarih için yarış merkezi döndürmedi.');
    }
    return raw
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .where((venue) =>
            venue['id'] != null &&
            venue['name'] != null &&
            venue['url'] != null)
        .toList();
  }

  Future<Map<String, dynamic>> fetchMeeting(
    String isoDate, Map<String, dynamic> venue,
  ) async {
    final id = venue['id']?.toString();
    if (id == null || id.isEmpty) {
      throw Exception('TJK yarış merkezi kimliği eksik.');
    }
    final data = await _workerGet({'date': isoDate, 'venueId': id});
    final races = (data['races'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map>()
        .map((race) => Map<String, dynamic>.from(race))
        .toList();
    final pools = (data['sixliPools'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map>()
        .map((pool) => Map<String, dynamic>.from(pool))
        .where((pool) =>
            (pool['races'] as List<dynamic>? ?? <dynamic>[]).length == 6)
        .toList();
    final runnerCount = (data['runnerCount'] as num?)?.toInt() ??
        races.fold<int>(0, (sum, race) =>
            sum + ((race['runners'] as List<dynamic>?)?.length ?? 0));
    if (races.isEmpty || runnerCount == 0) {
      throw Exception('TJK_RACE_CARD_EMPTY: Worker yarış/at tablosu döndürmedi; veri kullanılmadı.');
    }
    if (races.any((race) =>
        (race['runners'] as List<dynamic>? ?? <dynamic>[]).isEmpty)) {
      throw Exception('TJK_RACE_CARD_INCOMPLETE: Eksik at listesi bulundu; veri kullanılmadı.');
    }
    return {
      'races': races,
      'sixliPools': pools,
      'runnerCount': runnerCount,
      'source': 'TJK',
      'officialUrl': data['officialUrl'],
      'programPdfUrl': data['programPdfUrl'],
    };
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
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
    // Gemini receives only the validated TJK race card. No secondary source is used.
    final allowed = races.map((race) => (race['runners'] as List)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Tek veri kaynağı TJK'nin resmi günlük yarış programıdır. Yalnızca aşağıdaki doğrulanmış TJK koşu ve at verisini kullan. Başka hiçbir kaynaktan veri alma. At numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Azami kupon bütçesi: $maxBudgetTL TL. Her kombinasyon 1 TL kabul edilir; seçilen at adetlerinin çarpımı bu bütçeyi kesinlikle aşmamalı.
Favorileri ve sürprizleri birlikte değerlendir; bütçeye sığan en dengeli dağılımı yap.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular (tek kaynak: TJK resmi programı): ${jsonEncode(races)}
TJK koşu/at listesi kimlik ve numara bakımından tek yetkili listedir. Herhangi bir kaynakta bulunmayan oran, AGF, form, jokey veya istatistiği uydurma.
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
    print('[gemini] prompt_chars=${prompt.length} source=TJK');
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
