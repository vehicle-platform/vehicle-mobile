import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:vehicle_mobile/models/bringup_result.dart';
import 'package:vehicle_mobile/models/ride_summary.dart';
import 'package:vehicle_mobile/services/auth_events.dart';
import 'package:vehicle_mobile/services/http_client_factory.dart';
import 'package:vehicle_mobile/services/http_message.dart';
import 'package:vehicle_mobile/services/token_guard.dart';

/// TCP connect limit of the default client, like the upload client.
const Duration rideConnectTimeout = Duration(seconds: 10);

/// Upper bound for one read request (connect, response).
const Duration rideTotalTimeout = Duration(seconds: 30);

/// Outcome of one read-only ride request against vehicle-server.
enum RideOutcome {
  ok,
  unauthorized,
  notFound,
  invalid,
  unavailable,
  failed,
  unsupported
}

class RideResult<T> {
  const RideResult(this.outcome,
      {this.data, this.statusCode, this.message, this.unreachable = false});

  final RideOutcome outcome;
  final T? data;
  final int? statusCode;
  final String? message;

  /// True when no answer came from the server (network error or timeout).
  final bool unreachable;

  bool get isSuccess => outcome == RideOutcome.ok && data != null;
}

/// Read-only client for the vehicle-server GET routes used by the app.
///
/// The [http.Client] is injectable so this is unit-testable with
/// `package:http/testing.dart`'s `MockClient`.
class RideClient {
  RideClient(
      {http.Client? httpClient, Duration totalTimeout = rideTotalTimeout})
      : _httpClient =
            httpClient ?? createHttpClient(connectTimeout: rideConnectTimeout),
        _totalTimeout = totalTimeout;

  final http.Client _httpClient;
  final Duration _totalTimeout;

  Future<RideResult<RidesTable>> listRides({
    required String baseUrl,
    required String apiToken,
    DateTime? from,
    DateTime? to,
    List<String>? names,
  }) {
    return _get(
        _ridesUri(baseUrl, from, to, names), apiToken, RidesTable.fromJson);
  }

  Future<RideResult<RideSummary>> getSummary({
    required String baseUrl,
    required String apiToken,
    required String sessionId,
  }) {
    return _get(
        _summaryUri(baseUrl, sessionId), apiToken, RideSummary.fromJson);
  }

  Future<RideResult<Map<String, Object?>>> getReport({
    required String baseUrl,
    required String apiToken,
    required String sessionId,
  }) {
    return _get(_reportUri(baseUrl, sessionId), apiToken, _reportObject);
  }

  Future<RideResult<BringupResult>> getBringup({
    required String baseUrl,
    required String apiToken,
    required String sessionId,
    required String gate,
  }) {
    return _get(
        _bringupUri(baseUrl, sessionId, gate), apiToken, BringupResult.fromJson,
        notFoundMeansUnsupported: true);
  }

  /// Fault catalogue of the vehicle (`GET /faults`): the server's own entries,
  /// shown as sent.
  Future<RideResult<List<Map<String, Object?>>>> listFaults({
    required String baseUrl,
    required String apiToken,
  }) {
    return _get(Uri.parse('${_withoutTrailingSlash(baseUrl)}/faults'), apiToken,
        _faultEntries);
  }

  Future<RideResult<T>> _get<T>(
      Uri uri, String apiToken, T Function(Object? json) parse,
      {bool notFoundMeansUnsupported = false}) async {
    final refusal = tokenSendRefusal(uri.toString());
    if (refusal != null) {
      return RideResult(RideOutcome.failed, message: refusal);
    }
    try {
      final response = await _httpClient.get(
        uri,
        headers: {
          'Authorization': 'Bearer $apiToken',
          'Accept': 'application/json',
        },
      ).timeout(_totalTimeout);

      switch (response.statusCode) {
        case 200:
          try {
            return RideResult(
              RideOutcome.ok,
              data: parse(jsonDecode(response.body)),
              statusCode: 200,
            );
          } on FormatException catch (error) {
            return RideResult(RideOutcome.failed,
                statusCode: 200, message: error.message);
          }
        case 401:
          AuthEvents.reportUnauthorized();
          return RideResult(
            RideOutcome.unauthorized,
            statusCode: 401,
            message: extractHttpMessage(response) ??
                'unauthorized (check the API token in Settings)',
          );
        case 404:
          final detail = extractHttpMessage(response);
          if (notFoundMeansUnsupported &&
              detail?.trim().toLowerCase() == 'not found') {
            return RideResult(
              RideOutcome.unsupported,
              statusCode: 404,
              message: 'this server has no bring-up check',
            );
          }
          return RideResult(
            RideOutcome.notFound,
            statusCode: 404,
            message: detail ?? 'not found',
          );
        case 422:
          return RideResult(
            RideOutcome.invalid,
            statusCode: 422,
            message: extractHttpMessage(response) ?? 'invalid request',
          );
        case 503:
          return RideResult(
            RideOutcome.unavailable,
            statusCode: 503,
            message: extractHttpMessage(response) ??
                'server has no API token configured',
          );
        default:
          return RideResult(
            RideOutcome.failed,
            statusCode: response.statusCode,
            message:
                extractHttpMessage(response) ?? 'HTTP ${response.statusCode}',
          );
      }
    } on TimeoutException {
      return RideResult(
        RideOutcome.failed,
        unreachable: true,
        message:
            'timed out after ${_totalTimeout.inSeconds} s (is the server reachable from this network?)',
      );
    } catch (error) {
      if (isNetworkError(error)) {
        return RideResult(RideOutcome.failed,
            unreachable: true, message: 'network error: $error');
      }
      return RideResult(RideOutcome.failed, message: error.toString());
    }
  }
}

Uri _ridesUri(
    String baseUrl, DateTime? from, DateTime? to, List<String>? names) {
  final query = <String, String>{};
  if (from != null) query['from'] = dayStartUtc(from);
  if (to != null) query['to'] = dayEndUtc(to);
  if (names != null && names.isNotEmpty) query['names'] = names.join(',');
  final uri = Uri.parse('${_withoutTrailingSlash(baseUrl)}/rides');
  return query.isEmpty ? uri : uri.replace(queryParameters: query);
}

Uri _summaryUri(String baseUrl, String sessionId) {
  final base = _withoutTrailingSlash(baseUrl);
  return Uri.parse('$base/sessions/${Uri.encodeComponent(sessionId)}/summary');
}

Uri _reportUri(String baseUrl, String sessionId) {
  final base = _withoutTrailingSlash(baseUrl);
  return Uri.parse('$base/sessions/${Uri.encodeComponent(sessionId)}/report');
}

Uri _bringupUri(String baseUrl, String sessionId, String gate) {
  final base = _withoutTrailingSlash(baseUrl);
  return Uri.parse('$base/sessions/${Uri.encodeComponent(sessionId)}/bringup')
      .replace(queryParameters: {'gate': gate});
}

/// First instant of the picked calendar day in the phone's time zone, as UTC.
/// A bare date would be read by vehicle-server as the UTC day, which puts a
/// ride shortly after local midnight on the day before.
String dayStartUtc(DateTime day) =>
    DateTime(day.year, day.month, day.day).toUtc().toIso8601String();

/// Last instant of the picked calendar day (`/rides` `to` is inclusive).
String dayEndUtc(DateTime day) => DateTime(day.year, day.month, day.day + 1)
    .subtract(const Duration(microseconds: 1))
    .toUtc()
    .toIso8601String();

String _withoutTrailingSlash(String url) =>
    url.endsWith('/') ? url.substring(0, url.length - 1) : url;

Map<String, Object?> _reportObject(Object? json) {
  if (json is! Map) throw const FormatException('report is not an object');
  final result = <String, Object?>{};
  for (final entry in json.entries) {
    if (entry.key is! String) {
      throw const FormatException('report has a non-string key');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

List<Map<String, Object?>> _faultEntries(Object? json) {
  if (json is! Map || json['entries'] is! List) {
    throw const FormatException('faults reply has no entries');
  }
  return [
    for (final entry in json['entries'] as List)
      if (entry is Map)
        {for (final e in entry.entries) e.key.toString(): e.value},
  ];
}
