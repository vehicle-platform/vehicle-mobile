import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/models/chat_message.dart';
import 'package:vehicle_mobile/services/chat_client.dart';

http.Response _json(int status, Object body,
        {Map<String, String> headers = const {}}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...headers},
    );

Map<String, Object?> _answer(
        {String source = 'llm', Object? tool, Object? result}) =>
    {
      'answer': 'Your last ride was 12.4 km.',
      'source': source,
      'tool': tool,
      'result': result,
      'elapsed_ms': 812,
    };

ChatClient _client(http.Response Function(http.Request) handler) =>
    ChatClient(httpClient: MockClient((request) async => handler(request)));

void main() {
  test('posts message, session_id and locale with the bearer token', () async {
    late http.Request captured;
    final client = _client((request) {
      captured = request;
      return _json(200, _answer());
    });
    final result = await client.send(
      baseUrl: 'https://vehicle.example.com/',
      apiToken: 'secret-token',
      message: 'How was my last ride?',
      sessionId: 'abc',
    );
    expect(result.isSuccess, isTrue);
    expect(captured.method, 'POST');
    expect(captured.url.toString(), 'https://vehicle.example.com/chat');
    expect(captured.headers['Authorization'], 'Bearer secret-token');
    expect(jsonDecode(captured.body), {
      'message': 'How was my last ride?',
      'session_id': 'abc',
      'locale': 'en'
    });
  });

  test('sends the UI locale; unsupported codes fall back to en', () async {
    final bodies = <Map<String, dynamic>>[];
    final client = _client((request) {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      return _json(200, _answer());
    });
    for (final code in ['tr', 'TR', 'de']) {
      await client.send(
        baseUrl: 'https://vehicle.example.com',
        apiToken: 't',
        message: 'hi',
        locale: code,
      );
    }
    expect([for (final b in bodies) b['locale']], ['tr', 'tr', 'en']);
  });

  test('a missing session id is sent as null', () async {
    late http.Request captured;
    final client = _client((request) {
      captured = request;
      return _json(200, _answer());
    });
    await client.send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(jsonDecode(captured.body)['session_id'], isNull);
  });

  test(
      'parses the answer, source, tool, result and elapsed time (UTF-8 intact)',
      () async {
    final client = _client((_) => _json(
        200,
        _answer(
          source: 'template',
          tool: {
            'name': 'get_ride_summary',
            'arguments': {'session_id': 'abc'},
          },
          result: {'distance_km': 12.4},
        )));
    final result =
        await client.send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    final answer = result.answer!;
    expect(answer.answer, 'Your last ride was 12.4 km.');
    expect(answer.source, ChatSource.template);
    expect(answer.tool!.name, 'get_ride_summary');
    expect(answer.tool!.arguments, {'session_id': 'abc'});
    expect(answer.result, {'distance_km': 12.4});
    expect(answer.elapsedMs, 812);
  });

  test('a null tool stays null', () async {
    final client = _client((_) => _json(200, _answer(source: 'unsupported')));
    final answer =
        (await client.send(baseUrl: 'https://s', apiToken: 't', message: 'x'))
            .answer!;
    expect(answer.tool, isNull);
    expect(answer.source, ChatSource.unsupported);
  });

  test('401 is a token problem', () async {
    final client = _client((_) => _json(401, {'detail': 'invalid token'}));
    final result =
        await client.send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.unauthorized);
  });

  test('422 carries the validation message (string and FastAPI list forms)',
      () async {
    var result =
        await _client((_) => _json(422, {'detail': 'message too long'}))
            .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.invalid);
    expect(result.message, 'message too long');

    result = await _client((_) => _json(422, {
          'detail': [
            {
              'msg': 'String should have at most 500 characters',
              'loc': ['body', 'message']
            },
          ],
        })).send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.message, 'String should have at most 500 characters');
  });

  test(
      '429 parses Retry-After seconds, and tolerates a missing or non-numeric header',
      () async {
    var result = await _client((_) => _json(429, {'detail': 'rate limited'},
            headers: {'retry-after': '17'}))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.rateLimited);
    expect(result.retryAfterSeconds, 17);

    result = await _client((_) => _json(429, {'detail': 'rate limited'}))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.rateLimited);
    expect(result.retryAfterSeconds, isNull);

    result = await _client((_) => _json(429, {},
            headers: {'retry-after': 'Wed, 21 Oct 2026 07:28:00 GMT'}))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.retryAfterSeconds, isNull);
  });

  test('503 chat disabled is "disabled"; another 503 is a failure', () async {
    var result = await _client((_) => _json(503, {'detail': 'chat disabled'}))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.disabled);

    result =
        await _client((_) => _json(503, {'detail': 'no api token configured'}))
            .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.failed);
    expect(result.message, 'no api token configured');
  });

  group('time limit of a streamed answer', () {
    String event(String name, Object data) =>
        'event: $name\ndata: ${jsonEncode(data)}\n\n';

    Future<ChatResult> ask(
            Stream<List<int>> body, List<String> spoken, Duration limit) =>
        ChatClient(
          httpClient: MockClient.streaming((_, __) async =>
              http.StreamedResponse(body, 200,
                  headers: {'content-type': 'text/event-stream'})),
          totalTimeout: limit,
        ).send(
            baseUrl: 'https://vehicle.example.test',
            apiToken: 't',
            message: 'hi',
            onSentence: spoken.add);

    test('a slow answer that keeps arriving is not cut off', () async {
      Stream<List<int>> body() async* {
        for (var i = 1; i <= 6; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          yield utf8.encode(event('sentence', {'text': 'Sentence $i.'}));
        }
        yield utf8.encode(event('done', {
          'response': {'answer': 'All.', 'source': 'llm'},
          'replaced': false,
          'rest': '',
        }));
      }

      final spoken = <String>[];
      final r = await ask(body(), spoken, const Duration(milliseconds: 400));
      expect(r.outcome, ChatOutcome.ok);
      expect(spoken, hasLength(6));
    });

    test('a stalled answer is "unreachable" and hands out nothing later',
        () async {
      final body = StreamController<List<int>>();
      final spoken = <String>[];
      body.add(utf8.encode(event('sentence', {'text': 'First.'})));
      final r =
          await ask(body.stream, spoken, const Duration(milliseconds: 50));
      expect(r.outcome, ChatOutcome.unreachable);
      expect(body.hasListener, isFalse);
      body.add(utf8.encode(event('sentence', {'text': 'Late.'})));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(spoken, ['First.']);
    });
  });

  test('a network error is "unreachable", also a timeout', () async {
    var result = await ChatClient(
            httpClient: MockClient(
                (_) async => throw const SocketException('no route')))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.unreachable);

    result = await ChatClient(
            httpClient:
                MockClient((_) async => throw http.ClientException('refused')))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.unreachable);

    result = await ChatClient(
      httpClient: MockClient((_) => Future.delayed(
          const Duration(seconds: 1), () => _json(200, _answer()))),
      totalTimeout: const Duration(milliseconds: 20),
    ).send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.unreachable);
  });

  test('a malformed 200 body is a failure, not an exception', () async {
    final result = await _client((_) => http.Response('[]', 200))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.failed);
  });

  test('another status is a failure with the server detail', () async {
    final result = await _client((_) => _json(500, {'detail': 'boom'}))
        .send(baseUrl: 'https://s', apiToken: 't', message: 'x');
    expect(result.outcome, ChatOutcome.failed);
    expect(result.statusCode, 500);
    expect(result.message, 'boom');
  });

  test('the token is never sent over plain http to a public host', () async {
    var requests = 0;
    final client = _client((_) {
      requests++;
      return _json(200, _answer());
    });
    final result = await client.send(
        baseUrl: 'http://203.0.113.9:8000', apiToken: 'secret', message: 'x');
    expect(result.outcome, ChatOutcome.failed);
    expect(result.message, contains('plain http://'));
    expect(requests, 0);
  });

  group('streaming (T80)', () {
    String sse(List<(String, Object)> events) => events
        .map((e) => 'event: ${e.$1}\ndata: ${jsonEncode(e.$2)}\n\n')
        .join();

    http.Response stream(String body) =>
        http.Response.bytes(utf8.encode(body), 200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'});

    test('hands out sentences, then the answer and the rest to speak',
        () async {
      final paths = <String>[];
      final client = _client((request) {
        paths.add(request.url.path);
        return stream(sse([
          ('sentence', {'text': 'Your last ride'}),
          ('sentence', {'text': ' was long.'}),
          (
            'done',
            {
              'response': {
                ..._answer(),
                'answer': 'Your last ride was long. It was 12.4 km.'
              },
              'replaced': false,
              'rest': ' It was 12.4 km.',
              'first_sentence_ms': 420,
            }
          ),
        ]));
      });
      final got = <String>[];
      final result = await client.send(
          baseUrl: 'https://bike.example.com',
          apiToken: 't',
          message: 'last ride',
          onSentence: got.add);
      expect(paths, ['/chat/stream']);
      expect(got, ['Your last ride', ' was long.']);
      expect(result.isSuccess, isTrue);
      expect(result.streamRest, ' It was 12.4 km.');
      expect(result.streamReplaced, isFalse);
      expect(result.answer!.answer, 'Your last ride was long. It was 12.4 km.');
    });

    test('replaced and error events are reported', () async {
      final replaced = await _client((_) => stream(sse([
                ('sentence', {'text': 'A.'}),
                (
                  'done',
                  {
                    'response': _answer(source: 'template'),
                    'replaced': true,
                    'rest': 'Your last ride was 12.4 km.',
                    'first_sentence_ms': 10,
                  }
                ),
              ])))
          .send(
              baseUrl: 'https://b.example',
              apiToken: 't',
              message: 'x',
              onSentence: (_) {});
      expect(replaced.streamReplaced, isTrue);
      expect(replaced.streamRest, 'Your last ride was 12.4 km.');

      final failed = await _client((_) => stream(sse([
                ('error', {'detail': 'chat failed'}),
              ])))
          .send(
              baseUrl: 'https://b.example',
              apiToken: 't',
              message: 'x',
              onSentence: (_) {});
      expect(failed.outcome, ChatOutcome.failed);
      expect(failed.message, 'chat failed');
    });

    test('an older server without the route falls back to /chat', () async {
      final paths = <String>[];
      final client = _client((request) {
        paths.add(request.url.path);
        return request.url.path == '/chat/stream'
            ? _json(404, {'detail': 'Not Found'})
            : _json(200, _answer());
      });
      final result = await client.send(
          baseUrl: 'https://b.example',
          apiToken: 't',
          message: 'x',
          onSentence: (_) {});
      expect(paths, ['/chat/stream', '/chat']);
      expect(result.isSuccess, isTrue);
      expect(result.streamRest, isNull);
    });

    test('the route\'s own 404 (unknown conversation) is not retried',
        () async {
      final paths = <String>[];
      final result = await _client((request) {
        paths.add(request.url.path);
        return _json(404, {'detail': 'unknown conversation'});
      }).send(
          baseUrl: 'https://b.example',
          apiToken: 't',
          message: 'x',
          onSentence: (_) {});
      expect(paths, ['/chat/stream']);
      expect(result.outcome, ChatOutcome.failed);
    });
  });
}
