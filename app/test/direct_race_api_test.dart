import 'dart:convert';

import 'package:altili_ganyan_bul/direct_race_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<Map<String, dynamic>> _races() => List.generate(6, (index) => {
      'number': index + 3,
      'runners': [
        {'number': 1, 'name': 'At A'},
        {'number': 2, 'name': 'At B'},
      ],
    });

http.Response _geminiResponse(List<Map<String, dynamic>> picks) {
  return http.Response(
    jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': jsonEncode({'picks': picks})}
            ]
          }
        }
      ]
    }),
    200,
    headers: {'content-type': 'application/json'},
  );
}

List<Map<String, dynamic>> _validPicks() => List.generate(
      6,
      (index) => {
        'raceNumber': index + 3,
        'horseNumbers': [1],
        'reason': 'Fixture response',
      },
    );

List<Map<String, dynamic>> _verifiedResearch() => [
      {
        'id': 'fixture-source',
        'name': 'Fixture source',
        'status': 'verified',
        'excerpt': '18.12.2026 Antalya At A At B',
      },
    ];

List<Map<String, dynamic>> _unavailableSecondaryResearch() => [
      {
        'id': 'ganyan_canavari',
        'name': 'Ganyan Canavarı',
        'status': 'no_readable_data',
        'excerpt': '',
      },
    ];

void main() {
  group('Cloudflare Worker TJK transport', () {
    test('reads the official venue list through the existing Worker', () async {
      Uri? requested;
      final api = DirectRaceApi(client: MockClient((request) async {
        requested = request.url;
        return http.Response(jsonEncode({
          'ok': true,
          'source': 'TJK',
          'venues': [
            {'id': '7', 'name': 'Antalya', 'url': 'https://www.tjk.org/program?SehirId=7'}
          ],
        }), 200, headers: {'content-type': 'application/json'});
      }));
      addTearDown(api.close);
      final venues = await api.fetchVenues('2026-12-18');
      expect(requested!.host, 'altili-ganyan-bul.iselbisecim.workers.dev');
      expect(requested!.path, '/api/races');
      expect(requested!.queryParameters['date'], '2026-12-18');
      expect(venues.single['id'], '7');
      expect(venues.single['name'], 'Antalya');
    });

    test('loads complete sixli race cards through the Worker', () async {
      final races = _races().map((race) => {
        ...race,
        'title': 'Koşu ${race['number']}',
      }).toList();
      final api = DirectRaceApi(client: MockClient((request) async {
        expect(request.url.queryParameters['venueId'], '7');
        return http.Response(jsonEncode({
          'ok': true,
          'source': 'TJK',
          'races': races,
          'runnerCount': 12,
          'sixliPools': [{'sixliNumber': 1, 'races': races}],
        }), 200, headers: {'content-type': 'application/json'});
      }));
      addTearDown(api.close);
      final result = await api.fetchMeeting('2026-12-18', {'id': '7'});
      expect(result['source'], 'TJK');
      expect(result['runnerCount'], 12);
      expect((result['sixliPools'] as List), hasLength(1));
    });

    test('fails closed when Worker returns no official venues', () async {
      final api = DirectRaceApi(client: MockClient((request) async =>
        http.Response(jsonEncode({'ok': true, 'source': 'TJK', 'venues': []}), 200)));
      addTearDown(api.close);
      await expectLater(api.fetchVenues('2026-12-18'), throwsA(isA<Exception>()));
    });
  });

  group('Direct two-source fetch status', () {
    test('marks TJK HTTP 403 as blocked instead of parsing it', () async {
      final api = DirectRaceApi(client: MockClient((request) async =>
          http.Response('Access denied', 403)));
      addTearDown(api.close);

      await expectLater(
        api.fetchVenues('2026-12-18'),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('TJK_WORKER_UNAVAILABLE'),
        )),
      );
    });

    test('marks Ganyan Canavarı HTTP 429 as blocked with no raw content', () async {
      final api = DirectRaceApi(client: MockClient((request) async =>
          http.Response('rate limited', 429)));
      addTearDown(api.close);

      final result = (await api.fetchComparisonSources(
        date: '2026-12-18',
        venue: 'Antalya',
        races: _races(),
      )).single;

      expect(result['id'], 'ganyan_canavari');
      expect(result['status'], 'blocked');
      expect(result['httpStatus'], 429);
      expect(result['excerpt'], '');
      expect(result['parsedCount'], 0);
    });

    test('marks Ganyan Canavarı JavaScript loading shell as missing', () async {
      final api = DirectRaceApi(client: MockClient((request) async =>
          http.Response('<html><body>Yükleniyor..Lütfen Bekleyiniz</body></html>', 200)));
      addTearDown(api.close);

      final result = (await api.fetchComparisonSources(
        date: '2026-12-18',
        venue: 'Antalya',
        races: _races(),
      )).single;

      expect(result['status'], 'missing');
      expect(result['excerpt'], '');
      expect(result['parsedCount'], 0);
    });

    test('verifies Ganyan only when date, venue and multiple TJK horses match', () async {
      final api = DirectRaceApi(client: MockClient((request) async =>
          http.Response(
            '<html><body>18.12.2026 Antalya At A At B Yarış Programı</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          )));
      addTearDown(api.close);

      final result = (await api.fetchComparisonSources(
        date: '2026-12-18',
        venue: 'Antalya',
        races: _races(),
      )).single;

      expect(result['status'], 'verified');
      expect(result['parsedCount'], 2);
      expect(result['excerpt'], contains('At A'));
    });
  });

  group('DirectRaceApi Gemini transport and strict validation', () {
    test('uses mocked Gemini HTTP and accepts six consecutive valid legs', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.host, 'generativelanguage.googleapis.com');
        expect(request.url.queryParameters['key'], 'fixture-only-key');
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload['contents'], isA<List>());
        expect((payload['contents'] as List).first['parts'].first['text'], contains('Azami kupon bütçesi: 100.0 TL'));
        return _geminiResponse(_validPicks());
      });
      final api = DirectRaceApi(client: client, geminiApiKey: 'fixture-only-key');
      addTearDown(api.close);

      expect(api.hasGeminiKey, isTrue);
      final picks = await api.generatePicks(
        date: '2026-12-18',
        venue: 'Antalya',
        races: _races(),
        scenario: 'test',
        research: _verifiedResearch(),
        maxBudgetTL: 100,
      );

      expect(requests, 1);
      expect(picks, hasLength(6));
      expect(picks.map((p) => p['raceNumber']), [3, 4, 5, 6, 7, 8]);
      expect((picks.first['horses'] as List).single['number'], 1);
    });

    test('continues with validated TJK card when Ganyan Canavarı has no readable data', () async {
      String? prompt;
      final api = DirectRaceApi(
        client: MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          prompt = (((payload['contents'] as List).first as Map)['parts'] as List)
              .first['text'] as String;
          return _geminiResponse(_validPicks());
        }),
        geminiApiKey: 'fixture-only-key',
      );
      addTearDown(api.close);

      final picks = await api.generatePicks(
        date: '2026-12-18',
        venue: 'Antalya',
        races: _races(),
        scenario: 'test',
        research: _unavailableSecondaryResearch(),
        maxBudgetTL: 100,
      );

      expect(picks, hasLength(6));
      expect(prompt, contains('TJK resmi günlük yarış programı birincil'));
      expect(prompt, contains('yalnızca status=verified'));
      expect(prompt, contains('TJK verisi tam ise Ganyan Canavarı\'nın erişilememesi analizi durdurmaz'));
    });

    test('rejects any horse number absent from its official TJK race list', () async {
      final picks = _validPicks();
      picks[2]['horseNumbers'] = [99];
      final api = DirectRaceApi(
        client: MockClient((_) async => _geminiResponse(picks)),
        geminiApiKey: 'fixture-only-key',
      );
      addTearDown(api.close);

      await expectLater(
        api.generatePicks(
          date: '2026-12-18',
          venue: 'Antalya',
          races: _races(),
          scenario: 'test',
          research: _verifiedResearch(),
          maxBudgetTL: 100,
        ),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('TJK listesinde olmayan at numarası'),
        )),
      );
    });

    test('rejects fewer than six legs before making any network request', () async {
      var requests = 0;
      final api = DirectRaceApi(
        client: MockClient((_) async {
          requests++;
          return _geminiResponse(_validPicks());
        }),
        geminiApiKey: 'fixture-only-key',
      );
      addTearDown(api.close);

      await expectLater(
        api.generatePicks(
          date: '2026-12-18',
          venue: 'Antalya',
          races: _races().take(5).toList(),
          scenario: 'test',
          research: _verifiedResearch(),
          maxBudgetTL: 100,
        ),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('tam altı doğrulanmış ayak'),
        )),
      );
      expect(requests, 0);
    });

    test('rejects an empty leg instead of fabricating a selection', () async {
      final picks = _validPicks();
      picks[4]['horseNumbers'] = <int>[];
      final api = DirectRaceApi(
        client: MockClient((_) async => _geminiResponse(picks)),
        geminiApiKey: 'fixture-only-key',
      );
      addTearDown(api.close);

      await expectLater(
        api.generatePicks(
          date: '2026-12-18',
          venue: 'Antalya',
          races: _races(),
          scenario: 'test',
          research: _verifiedResearch(),
          maxBudgetTL: 100,
        ),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('gerçek veriye dayalı seçim yok'),
        )),
      );
    });
  });
}
