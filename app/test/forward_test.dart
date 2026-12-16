import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hanashi/data/mock_chat_repository.dart';
import 'package:hanashi/data/models.dart';
import 'package:hanashi/ui/chat/message_bubble.dart';

import 'support/test_app.dart';

void main() {
  setUpAll(loadRealFonts);

  const snacks = 'Yes! I will bring snacks.';

  Future<MockChatRepository> openClubRoom(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    MockChatRepository? repo,
  }) async {
    final repository = repo ?? testRepository();
    await setSurfaceSize(tester, size);
    await tester.pumpWidget(testApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Club Room'));
    await tester.pumpAndSettle();
    return repository;
  }

  /// [text] as a message says it, not where a reply quotes it.
  Finder said(String text) => find.byElementPredicate((e) {
    if (e.widget case Text(:final data, :final textSpan) when (data ?? textSpan?.toPlainText()) == text) {
      var quoted = false;
      e.visitAncestorElements((a) => !(quoted = a.widget.key == const Key('reply-quote')));
      return !quoted;
    }
    return false;
  });

  Future<void> openForward(WidgetTester tester, Finder message) async {
    await tester.longPress(message);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('action-forward')));
    await tester.pumpAndSettle();
  }

  Future<void> forwardTo(WidgetTester tester, List<String> chats, {String? note}) async {
    for (final id in chats) {
      await tester.tap(find.byKey(ValueKey('forward-to-$id')));
    }
    if (note != null) await tester.enterText(find.byKey(const Key('forward-note')), note);
    await tester.pump();
    await tester.tap(find.byKey(const Key('forward-send')));
    await tester.pumpAndSettle();
  }

  /// What [conv] has, as the repository has it.
  Future<List<ChatMessage>> messagesIn(WidgetTester tester, MockChatRepository repo, String conv) async =>
      (await tester.runAsync(() => repo.watchMessages(conv).first))!;

  Iterable<Key?> rows(WidgetTester tester) => tester.widgetList(find.byType(CheckboxListTile)).map((t) => t.key);

  testWidgets("it goes to the chats ticked, each time with the user's message after it", (tester) async {
    final repo = await openClubRoom(tester);
    await openForward(tester, said(snacks));
    expect(find.descendant(of: find.byKey(const Key('forward-preview')), matching: find.text(snacks)), findsOneWidget);
    // Newest first, this chat among them.
    expect(rows(tester), const [
      ValueKey('forward-to-dm-kumiko'),
      ValueKey('forward-to-dm-naoko'),
      ValueKey('forward-to-club'),
    ]);
    final send = find.byKey(const Key('forward-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'no chat ticked yet');
    await tester.tap(find.byKey(const ValueKey('forward-to-dm-naoko')));
    await tester.tap(find.byKey(const ValueKey('forward-to-dm-kumiko')));
    await tester.pump();
    expect(find.descendant(of: send, matching: find.text('Forward to 2')), findsOneWidget);

    await forwardTo(tester, const [], note: '  For the meeting  ');
    expect(find.text('Forwarded to 2 chats'), findsOneWidget);
    expect(find.byKey(const Key('forward-note')), findsNothing);
    for (final conv in ['dm-naoko', 'dm-kumiko']) {
      final [..., forward, note] = await messagesIn(tester, repo, conv);
      expect(
        (forward.senderId, forward.envelope.text, forward.envelope.timesForwarded, forward.state),
        (repo.me, snacks, 1, DeliveryState.sent),
      );
      expect((note.senderId, note.envelope.text, note.envelope.timesForwarded), (repo.me, 'For the meeting', 0));
    }
    expect((await messagesIn(tester, repo, 'club')).last.envelope.text, isNot('For the meeting'));
  });

  testWidgets('a reply goes without its quote, says it was forwarded, and is not for the user to edit', (tester) async {
    final repo = await openClubRoom(tester);
    const late = 'I will be a little late, start without me.';
    await openForward(tester, said(late));
    await forwardTo(tester, const ['club']);
    expect(find.widgetWithText(SnackBar, 'Forwarded'), findsOneWidget);

    final forward = (await messagesIn(tester, repo, 'club')).last;
    expect((forward.envelope.text, forward.envelope.timesForwarded, forward.replyTo), (late, 1, null));
    final bubble = find.ancestor(of: find.byKey(const Key('forwarded')), matching: find.byType(MessageBubble));
    expect(tester.widget<MessageBubble>(bubble).message.id, forward.id);
    expect(find.descendant(of: bubble, matching: find.byKey(const Key('reply-quote'))), findsNothing);

    // The user's own, but in someone's words: no Edit.
    await tester.longPress(find.descendant(of: bubble, matching: find.text(late)));
    await tester.pumpAndSettle();
    for (final (action, offered) in [('edit', false), ('delete', true), ('forward', true)]) {
      expect(find.byKey(ValueKey('action-$action')), offered ? findsOneWidget : findsNothing, reason: action);
    }
    // Forwarded on, it counts again.
    await tester.tap(find.byKey(const ValueKey('action-forward')));
    await tester.pumpAndSettle();
    await forwardTo(tester, const ['dm-naoko']);
    expect((await messagesIn(tester, repo, 'dm-naoko')).last.envelope.timesForwarded, 2);
  });

  testWidgets('not while it is still sending: its files may not be on the server yet', (tester) async {
    // Long enough for a long press and the actions to show meanwhile.
    const latency = Duration(seconds: 5);
    final repo = MockChatRepository(latency: latency, autoReply: false, now: testNow);
    addTearDown(repo.dispose);
    await openClubRoom(tester, repo: repo);
    unawaited(repo.sendText('club', 'On my way'));
    await tester.pumpAndSettle();
    Future<bool> offered() async {
      await tester.longPress(said('On my way'));
      await tester.pumpAndSettle();
      final forward = find.byKey(const ValueKey('action-forward')).evaluate().isNotEmpty;
      await tester.tapAt(const Offset(600, 20)); // Closes the actions.
      await tester.pumpAndSettle();
      return forward;
    }

    expect(await offered(), isFalse);
    await tester.pump(latency);
    expect(await offered(), isTrue);
  });

  testWidgets('the search finds chats by name and people by their ID; nobody blocked is offered', (tester) async {
    final repo = await openClubRoom(tester);
    await repo.blockContact('kumiko@localhost');
    await openForward(tester, said(snacks));
    expect(rows(tester), const [ValueKey('forward-to-dm-naoko'), ValueKey('forward-to-club')]);

    final search = find.byKey(const Key('forward-search'));
    for (final (query, found) in [
      ('ROOM', const [ValueKey('forward-to-club')]),
      ('naoko@local', const [ValueKey('forward-to-dm-naoko')]),
    ]) {
      await tester.enterText(search, query);
      await tester.pump();
      expect(rows(tester), found, reason: query);
    }
    await tester.enterText(search, 'kumiko');
    await tester.pump();
    expect(find.text('No chats match.'), findsOneWidget);
  });

  testWidgets('phone: forwarding to two chats, with a message', (tester) async {
    await openClubRoom(tester, size: const Size(400, 860));
    await openForward(tester, said(snacks));
    await tester.tap(find.byKey(const ValueKey('forward-to-dm-naoko')));
    await tester.tap(find.byKey(const ValueKey('forward-to-dm-kumiko')));
    await tester.enterText(find.byKey(const Key('forward-note')), 'For the meeting');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/phone_forward.png'));
  });
}
