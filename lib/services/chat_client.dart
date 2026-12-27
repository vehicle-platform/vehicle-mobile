import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:vehicle_mobile/models/chat_message.dart';
import 'package:vehicle_mobile/services/alerts/sse.dart';
import 'package:vehicle_mobile/services/notifications_client.dart';
import 'package:vehicle_mobile/services/auth_events.dart';
import 'package:vehicle_mobile/services/http_client_factory.dart';
import 'package:vehicle_mobile/services/http_message.dart';
import 'package:vehicle_mobile/services/token_guard.dart';

const Duration chatConnectTimeout = Duration(seconds: 10);

/// A small local model on a Raspberry Pi can take a while to answer.
const Duration chatTotalTimeout = Duration(seconds: 60);

/// Longest message the server accepts (`POST /chat`, 1..500 characters).
const int chatMaxMessageLength = 500;

enum ChatOutcome {
  ok,

  /// 401: the device token is missing or wrong; fix it in the host settings.
  unauthorized,

  /// 422: the server rejected the message.
  invalid,

  /// 429: too many requests; see [ChatResult.retryAfterSeconds].
  rateLimited,

  /// 503 `chat disabled`: the host runs without the assistant.
  disabled,

  /// No answer from the host (network error or timeout).
  unreachable,

  /// Any other failure (other status, malformed body, token refused).
  failed,
}

class ChatResult {
  const ChatResult(this.outcome,
      {this.answer,
      this.statusCode,
      this.message,
      this.retryAfterSeconds,
      this.streamRest,
      this.streamReplaced = false});

  final ChatOutcome outcome;
  final ChatAnswer? answer;
  final int? statusCode;

  /// Server detail text for [ChatOutcome.invalid] / [ChatOutcome.failed].
  final String? message;

  /// `Retry-After` of a 429 in seconds, when the server sent a number.
  final int? retryAfterSeconds;

  /// Streamed answers (T80): what is left to speak after the sentences that
  /// were already handed out, and whether those were replaced (then
  /// [streamRest] is the whole answer). Null when the answer was not streamed.
  final String? streamRest;
  final bool streamReplaced;

  bool get isSuccess => outcome == ChatOutcome.ok && answer != null;
}

/// Client of vehicle-server's `POST /chat` (D-121 item 1). The [http.Client]
/// is injectable so tests use `package:http/testing.dart`'s `MockClient`.
class ChatClient {
  ChatClient(
      {http.Client? httpClient, Duration totalTimeout = chatTotalTimeout})
      : _httpClient =
            httpClient ?? createHttpClient(connectTimeout: chatConnectTimeout),
        _totalTimeout = totalTimeout;

  final http.Client _httpClient;
  final Duration _totalTimeout;

  /// Sends [message]. With [onSentence] the answer is streamed from
  /// `POST /chat/stream` (T80): each sentence the server's output filter
  /// accepted is handed out at once (to start speech early) and the result
  /// carries [ChatResult.streamRest]. An older server without the route falls
  /// back to `POST /chat`.
  Future<ChatResult> send({
    required String baseUrl,
    required String apiToken,
    required String message,
    String? sessionId,
    String locale = 'en',
    String? conversationId,
    bool temporary = false,
    void Function(String sentence)? onSentence,
  }) async {
    final refusal = tokenSendRefusal(baseUrl);
    if (refusal != null) {
      return ChatResult(ChatOutcome.failed, message: refusal);
    }
    final base = baseUrl.trim();
    final root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final payload = <String, Object?>{
      'message': message,
      'session_id': sessionId,
      'locale': notificationsLocaleParam(locale),
      if (conversationId != null && !temporary)
        'conversation_id': conversationId,
      if (temporary) 'temporary': true,
    };
    final headers = {
      'Authorization': 'Bearer $apiToken',
      'Content-Type': 'application/json',
    };
    try {
      if (onSentence != null) {
        final streamed = await _stream(root, headers, payload, onSentence);
        if (streamed != null) return streamed;
      }
      final response = await _httpClient
          .post(
            Uri.parse('$root/chat'),
            headers: {...headers, 'Accept': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(_totalTimeout);
      return _result(response);
    } on TimeoutException {
      return const ChatResult(ChatOutcome.unreachable, message: 'timed out');
    } catch (error) {
      if (isNetworkError(error)) {
        return ChatResult(ChatOutcome.unreachable, message: '$error');
      }
      return ChatResult(ChatOutcome.failed, message: '$error');
    }
  }

  /// The streamed answer, or null when the server has no `/chat/stream`
  /// route (the caller then uses `/chat`). The time limit applies to the wait
  /// for the server and to every pause in its answer, not to the whole: an
  /// answer that is still being read aloud is never cut off. When it runs out
  /// the stream is closed, so no late sentence is handed out.
  Future<ChatResult?> _stream(String root, Map<String, String> headers,
      Map<String, Object?> payload, void Function(String) onSentence) async {
    final request = http.Request('POST', Uri.parse('$root/chat/stream'))
      ..headers.addAll({...headers, 'Accept': 'text/event-stream'})
      ..body = jsonEncode(payload);
    final response = await _httpClient.send(request).timeout(_totalTimeout);
    if (response.statusCode != 200) {
      final full =
          await http.Response.fromStream(response).timeout(_totalTimeout);
      // FastAPI's own 404 for an unknown route says "Not Found"; the route's
      // own 404 (unknown conversation) is a real answer.
      if (full.statusCode == 405 ||
          (full.statusCode == 404 && extractHttpMessage(full) == 'Not Found')) {
        return null;
      }
      return _result(full);
    }
    final type = response.headers['content-type'] ?? '';
    if (!type.toLowerCase().startsWith('text/event-stream')) {
      // A whole JSON answer (a proxy or server that does not stream).
      return _result(
          await http.Response.fromStream(response).timeout(_totalTimeout));
    }
    await for (final event in parseSse(response.stream.timeout(_totalTimeout))) {
      Object? data;
      try {
        data = jsonDecode(event.data);
      } on FormatException {
        continue;
      }
      if (event.event == 'sentence') {
        final text = data is Map ? data['text'] : null;
        if (text is String && text.isNotEmpty) onSentence(text);
      } else if (event.event == 'done') {
        if (data is! Map) break;
        try {
          final answer = ChatAnswer.fromJson(data['response']);
          final rest = data['rest'];
          return ChatResult(
            ChatOutcome.ok,
            answer: answer,
            statusCode: 200,
            streamRest: rest is String ? rest : answer.answer,
            streamReplaced: data['replaced'] == true,
          );
        } on FormatException catch (error) {
          return ChatResult(ChatOutcome.failed,
              statusCode: 200, message: error.message);
        }
      } else if (event.event == 'error') {
        final detail = data is Map ? data['detail'] : null;
        return ChatResult(ChatOutcome.failed,
            statusCode: 200,
            message: detail is String ? detail : 'chat failed');
      }
    }
    return const ChatResult(ChatOutcome.failed,
        statusCode: 200, message: 'the answer stream ended early');
  }

  ChatResult _result(http.Response response) {
    switch (response.statusCode) {
      case 200:
        try {
          return ChatResult(
            ChatOutcome.ok,
            answer: ChatAnswer.fromJson(
                jsonDecode(utf8.decode(response.bodyBytes))),
            statusCode: 200,
          );
        } on FormatException catch (error) {
          return ChatResult(ChatOutcome.failed,
              statusCode: 200, message: error.message);
        }
      case 401:
        AuthEvents.reportUnauthorized();
        return ChatResult(ChatOutcome.unauthorized,
            statusCode: 401, message: extractHttpMessage(response));
      case 422:
        return ChatResult(
          ChatOutcome.invalid,
          statusCode: 422,
          message: _validationMessage(response) ?? 'invalid message',
        );
      case 429:
        return ChatResult(
          ChatOutcome.rateLimited,
          statusCode: 429,
          retryAfterSeconds:
              int.tryParse(response.headers['retry-after']?.trim() ?? ''),
        );
      case 503:
        final detail = extractHttpMessage(response);
        if (detail?.trim().toLowerCase() == 'chat disabled') {
          return const ChatResult(ChatOutcome.disabled, statusCode: 503);
        }
        return ChatResult(ChatOutcome.failed,
            statusCode: 503, message: detail ?? 'HTTP 503');
      default:
        return ChatResult(
          ChatOutcome.failed,
          statusCode: response.statusCode,
          message:
              extractHttpMessage(response) ?? 'HTTP ${response.statusCode}',
        );
    }
  }

  /// FastAPI 422 bodies carry `detail` as a string or a list of `{msg: ...}`.
  String? _validationMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is String && detail.isNotEmpty) return detail;
        if (detail is List) {
          final messages = [
            for (final item in detail)
              if (item is Map && item['msg'] is String) item['msg'] as String,
          ];
          if (messages.isNotEmpty) return messages.join('; ');
        }
      }
    } on FormatException {
      // fall through
    }
    return extractHttpMessage(response);
  }
}
