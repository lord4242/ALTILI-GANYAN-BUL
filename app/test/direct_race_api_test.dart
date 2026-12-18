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

void main() {
  group('TJK Worker transport', () {
    test('loads venues and official runner lists through the retained Worker URL', () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        if (request.url.queryParameters['venueId'] == null) {
          return http.Response(jsonEncode({
            'ok': true,
            'venues': [{'id': '7', 'name': 'Antalya', 'url': 'https://www.tjk.org/meeting'}],
          }), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({
          'ok': true,
          'races': List.generate(6, (index) => {
            'number': index + 3,
            'runners': [{'number': 1, 'name': 'At A'}],
          }),
          'sixliPools': [{'sixliNumber': 1, 'races': List.generate(6, (index) => {
            'number': index + 3,
            'runners': [{'number': 1, 'name': 'At A'}],
          })}],
        }), 200, headers: {'content-type': 'application/json'});
      });
      final api = DirectRaceApi(client: client, workerBaseUrl: 'https://worker.fixture');
      addTearDown(api.close);

      final venues = await api.fetchVenues('2026-12-18');
      final meeting = await api.fetchMeeting('2026-12-18', venues.single);

      expect(requests, hasLength(2));
      expect(requests.every((uri) => uri.host == 'worker.fixture'), isTrue);
      expect(requests.first.path, '/api/races');
      expect(requests.last.queryParameters['venueId'], '7');
      expect((meeting['races'] as List), hasLength(6));
      expect((meeting['sixliPools'] as List), hasLength(1));
    });

    test('does not silently fall back to direct TJK when Worker rejects the request', () async {
      final api = DirectRaceApi(
        client: MockClient((request) async => http.Response(
          jsonEncode({'ok': false, 'message': 'TJK upstream rate limited'}),
          503,
          headers: {'content-type': 'application/json'},
        )),
        workerBaseUrl: 'https://worker.fixture',
      );
      addTearDown(api.close);

      await expectLater(
        api.fetchVenues('2026-12-18'),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('TJK upstream rate limited'),
        )),
      );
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
        research: const [],
      );

      expect(requests, 1);
      expect(picks, hasLength(6));
      expect(picks.map((p) => p['raceNumber']), [3, 4, 5, 6, 7, 8]);
      expect((picks.first['horses'] as List).single['number'], 1);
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
          research: const [],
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
          research: const [],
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
          research: const [],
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
