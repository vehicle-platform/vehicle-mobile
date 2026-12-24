import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/services/conversations_client.dart';
import 'package:vehicle_mobile/ui/assistant/conversation_list.dart';
import 'package:vehicle_mobile/ui/assistant/conversations_controller.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Serves 120 conversations, newest first, 50 per page like the server.
class _Server {
  final List<String?> asked = [];
  int status = 200;
  Completer<void>? gate;

  static String _time(int i) =>
      '2026-12-01T10:${(i ~/ 60).toString().padLeft(2, '0')}:'
      '${(i % 60).toString().padLeft(2, '0')}.000Z';

  ConversationsController controller() => ConversationsController(
        client: ConversationsClient(httpClient: MockClient((req) async {
          final before = req.url.queryParameters['before'];
          asked.add(before);
          if (before != null) await gate?.future;
          if (status != 200) return http.Response('{}', status);
          final rows = [
            for (var i = 119; i >= 0; i--)
              if (before == null || _time(i).compareTo(before) < 0)
                {
                  'id': 'c$i',
                  'title': 'Chat $i',
                  'created': _time(i),
                  'updated': _time(i),
                  'mode': 'normal',
                },
          ].take(50).toList();
          return http.Response(
              jsonEncode({
                'conversations': rows,
                'next_before': rows.length == 50 ? rows.last['updated'] : null,
              }),
              200);
        })),
        target: () async => ('https://vehicle.example.test', 'tok'),
      );
}

void main() {
  test('older pages are appended until the list is complete', () async {
    final server = _Server();
    final c = server.controller();
    addTearDown(c.dispose);
    await c.load();
    expect(c.conversations, hasLength(50));
    expect(c.hasMore, isTrue);
    await c.loadMore();
    await c.loadMore();
    expect(c.conversations.map((e) => e.id),
        [for (var i = 119; i >= 0; i--) 'c$i']);
    expect(c.hasMore, isFalse);
    await c.loadMore();
    expect(server.asked, hasLength(3));
  });

  test('a failed page keeps the list and can be tried again', () async {
    final server = _Server();
    final c = server.controller();
    addTearDown(c.dispose);
    await c.load();
    server.status = 500;
    await c.loadMore();
    expect(c.loadMoreFailed, isTrue);
    expect(c.conversations, hasLength(50));
    expect(c.available, isTrue);
    server.status = 200;
    await c.loadMore();
    expect(c.loadMoreFailed, isFalse);
    expect(c.conversations, hasLength(100));
  });

  test('a page that arrives after a reload is dropped', () async {
    final server = _Server()..gate = Completer<void>();
    final c = server.controller();
    addTearDown(c.dispose);
    await c.load();
    final more = c.loadMore();
    await Future<void>.delayed(Duration.zero);
    await c.load();
    server.gate!.complete();
    await more;
    expect(c.conversations, hasLength(50));
    expect(c.loadingMore, isFalse);
  });

  testWidgets('the button at the end of the list loads older conversations',
      (tester) async {
    final c = _Server().controller();
    addTearDown(c.dispose);
    await tester.runAsync(c.load);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AnimatedBuilder(
        animation: c,
        builder: (_, __) => ConversationListPane(
          conversations: c.conversations,
          activeId: null,
          loading: c.loading,
          onSelect: (_) {},
          onNewChat: () {},
          onRename: (_, __) {},
          onDelete: (_) {},
          onSearch: (_) {},
          onRetry: c.load,
          onLoadMore: c.hasMore ? c.loadMore : null,
          loadingMore: c.loadingMore,
          loadMoreFailed: c.loadMoreFailed,
        ),
      ),
    ));
    final button = find.byKey(const ValueKey('older-chats-button'));
    await tester.scrollUntilVisible(button, 600,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.text('Show older conversations'), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(c.conversations, hasLength(100));
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('conv-row-c60')), 300,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.text('Chat 60'), findsOneWidget);
  });
}
