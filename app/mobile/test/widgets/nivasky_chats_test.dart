import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:zulip/api/model/events.dart';
import 'package:zulip/api/model/initial_snapshot.dart';
import 'package:zulip/api/model/model.dart';
import 'package:zulip/model/narrow.dart';
import 'package:zulip/model/nivasky_chats.dart';
import 'package:zulip/model/store.dart';
import 'package:zulip/notifications/android_display.dart';
import 'package:zulip/widgets/home.dart';
import 'package:zulip/widgets/message_list.dart';
import 'package:zulip/widgets/nivasky_bubble.dart';
import 'package:zulip/widgets/nivasky_info.dart';
import 'package:zulip/widgets/nivasky_new_chat.dart';
import 'package:zulip/widgets/profile.dart';

import '../api/fake_api.dart';
import '../example_data.dart' as eg;
import '../model/binding.dart';
import '../model/test_store.dart';
import 'test_app.dart';

void main() {
  TestZulipBinding.ensureInitialized();

  final teammate = eg.user(userId: 56, fullName: 'Test colleague');
  final admin = eg.user(userId: eg.selfUser.userId, fullName: eg.selfUser.fullName,
    role: UserRole.administrator);
  final group = eg.subscription(eg.stream(streamId: 1, name: 'Engineering'));
  final channel = eg.subscription(
    eg.stream(streamId: 2, name: 'Announcements', isBroadcast: true));

  const quoteOf11 = '<p><span class="user-mention silent" data-user-id="56">'
    'Test colleague</span> <a href="#narrow/channel/1-Engineering/topic//near/11">'
    'said</a>:</p>\n<blockquote>\n<p>First line</p>\n</blockquote>\n';
  final messages = [
    eg.streamMessage(id: 11, stream: group, sender: teammate, topic: 'Old subject A',
      content: '<p>First line</p>'),
    eg.streamMessage(id: 12, stream: group, sender: eg.selfUser, topic: 'Old subject B',
      content: '$quoteOf11<p>My answer</p>'),
    eg.streamMessage(id: 13, stream: group, sender: teammate, topic: '',
      content: '<p>\u{21AA} <em>Forwarded</em></p>\n<p>News from far away</p>'),
  ];

  /// The body of each request that changed something, by method and path.
  late List<(String, Map<String, String>)> sent;
  late PerAccountStore store;
  late bool groupWasRead;

  Map<String, dynamic>? respond(http.BaseRequest request) {
    final path = request.url.path.replaceFirst('/api/v1/', '');
    if (request.method != 'GET') {
      sent.add(('${request.method} $path', (request as http.Request).bodyFields));
      return switch (path) {
        'messages' => {'id': 50},
        'messages/flags/narrow' || 'messages/flags' => {
          'messages': <int>[], 'ignored_because_not_subscribed_channels': <int>[]},
        _ => {},
      };
    }
    if (path == 'messages') {
      final narrow = request.url.queryParameters['narrow']!;
      return eg.newestGetMessagesResult(foundOldest: true, messages: [
        if (narrow.contains('"operand":1,') || narrow.contains('"operand":1}'))
          ...messages,
      ]).toJson();
    }
    if (path == 'messages/11') {
      return {'message': messages[0].toJson()..['content'] = '**First** line'};
    }
    if (path.endsWith('/members')) return {'subscribers': [56, eg.selfUser.userId]};
    if (path.endsWith('/read_receipts')) return {'user_ids': [if (groupWasRead) 56]};
    return null;
  }

  Future<void> prepare(WidgetTester tester, Widget page, {double width = 390}) async {
    addTearDown(testBinding.reset);
    await tester.binding.setSurfaceSize(Size(width, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    sent = [];
    groupWasRead = false;
    await testBinding.globalStore.add(eg.selfAccount, eg.initialSnapshot(
      realmUsers: [admin, teammate],
      subscriptions: [group, channel],
      streams: [group, channel],
      recentPrivateConversations: [
        RecentDmConversation(userIds: [56], maxMessageId: 5)]));
    store = await testBinding.globalStore.perAccount(eg.selfAccount.id);
    (store.connection as FakeApiConnection).responder = respond;
    await store.addMessages([eg.dmMessage(id: 5, from: eg.selfUser, to: [teammate])]);
    await tester.pumpWidget(
      TestZulipApp(accountId: eg.selfAccount.id, child: page));
    await tester.pumpAndSettle();
  }

  void testPage(String description, Future<void> Function(WidgetTester tester) body) {
    testWidgets(description, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1)); // the mark-as-read request
      await tester.pump(const Duration(seconds: 1));
    });
  }

  final firstMessage = find.descendant(
    of: find.byKey(const ValueKey(11)), matching: find.textContaining('First line'));

  const groupPage = MessageListPage(initNarrow: ChannelNarrow(1));

  for (final width in [390.0, 1100.0]) {
    testPage('chat list at $width', (tester) async {
      await prepare(tester, const HomePage(), width: width);
      expect(find.text('NIVASKY'), findsOneWidget);
      expect(find.text('Engineering'), findsOneWidget);
      expect(find.text('Select a chat to start messaging'),
        width >= 850 ? findsOneWidget : findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Direct'));
      await tester.pumpAndSettle();
      expect(find.text('Engineering'), findsNothing);
      expect(find.text('Test colleague'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Groups'));
      await tester.pumpAndSettle();
      expect(find.text('Engineering'), findsOneWidget);
      expect(find.text('Test colleague'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'missing');
      await tester.pump();
      expect(find.text('Engineering'), findsNothing);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Engineering'));
      await tester.pumpAndSettle();
      expect(find.byType(MessageListPage), findsOneWidget);
      // All of a group's messages are one chat.
      expect(find.byType(MessageItem), findsNWidgets(3));
      expect(find.textContaining('Old subject'), findsNothing);
      expect(find.text('NIVASKY'), width >= 850 ? findsOneWidget : findsNothing);
    });
  }

  testPage('channels and settings have their own tabs', (tester) async {
    await prepare(tester, const HomePage());
    expect(find.text('Announcements'), findsNothing);
    await tester.tap(find.text('Channels'));
    await tester.pumpAndSettle();
    expect(find.text('Announcements'), findsOneWidget);
    expect(find.text('Engineering'), findsNothing);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    for (final row in ['Privacy', 'Chats', 'Notifications', 'About NIVASKY', 'Log out']) {
      expect(find.text(row), findsWidgets);
    }
    await tester.tap(find.text('Privacy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read receipts in groups'));
    await tester.pumpAndSettle();
    expect(sent.last.$1, 'PATCH settings');
    expect(sent.last.$2, {'send_stream_read_receipts': 'false'});
  });

  testPage('live messages notify until they are read', (tester) async {
    await prepare(tester, const HomePage());
    final incoming = eg.dmMessage(id: 44, from: teammate, to: [eg.selfUser], flags: []);
    AndroidNotificationDisplayManager.liveMessage(store, incoming);
    await tester.pumpAndSettle();
    expect(testBinding.androidNotificationHost.activeNotifications, isNotEmpty);
    AndroidNotificationDisplayManager.liveRead(store.account, [44]);
    await tester.pumpAndSettle();
    expect(testBinding.androidNotificationHost.activeNotifications, isEmpty);
  });

  testPage('messages are bubbles with quotes and a forwarded mark', (tester) async {
    await prepare(tester, groupPage);
    final bubbles = find.byType(MessageBubble);
    expect(bubbles, findsNWidgets(3));
    expect(tester.getTopLeft(firstMessage).dx, lessThan(100));
    expect(find.byType(QuoteBox), findsOneWidget);
    expect(tester.widget<QuoteBox>(find.byType(QuoteBox)).quote.preview, 'First line');
    expect(find.textContaining('said', findRichText: true), findsNothing);
    expect(find.text('Forwarded'), findsOneWidget);
    expect(find.textContaining('\u{21AA}', findRichText: true), findsNothing);
  });

  testPage('ticks turn blue when everyone has read', (tester) async {
    await prepare(tester, groupPage);
    Finder tick(IconData icon) => find.descendant(
      of: find.byType(MessageBubble), matching: find.byIcon(icon));
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(tick(Icons.done_rounded), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Sent')), findsAny);
    semantics.dispose();
    groupWasRead = true;
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(tick(Icons.done_all_rounded), findsOneWidget);
    expect(tick(Icons.done_rounded), findsNothing);
  });

  testPage('reply', (tester) async {
    await prepare(tester, groupPage);
    await tester.longPress(firstMessage);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Cancel reply'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Thanks');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Cancel reply'), findsNothing);

    final content = sent.singleWhere((it) => it.$1 == 'POST messages').$2['content']!;
    expect(content, matches(RegExp(
      r'^@_\*\*Test colleague\|56\*\* \[said\]\(.*/near/11\):\n'
      r'```quote\n\*\*First\*\* line\n```\n+Thanks$')));
    expect(quoteInMarkdown(content)?.preview, 'First line');
    expect(ownMarkdown(content), 'Thanks');
  });

  testPage('swiping a message replies to it', (tester) async {
    await prepare(tester, groupPage);
    await tester.drag(firstMessage, const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Cancel reply'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel reply'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Cancel reply'), findsNothing);
  });

  testPage('forward', (tester) async {
    await prepare(tester, groupPage);
    await tester.longPress(firstMessage);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forward'));
    await tester.pumpAndSettle();
    expect(find.byType(ForwardPage), findsOneWidget);
    await tester.tap(find.text('Test colleague'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ForwardPage), findsNothing);
    final body = sent.singleWhere((it) => it.$1 == 'POST messages').$2;
    expect(body['type'], anyOf('direct', 'private'));
    expect(body['content'], '\u{21AA} *Forwarded*\n\n**First** line');
  });

  testPage('calls and attachments', (tester) async {
    await prepare(tester, groupPage);
    const bridge = MethodChannel('nivasky/lan');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(bridge, null));
    for (final kind in ['Voice call', 'Video call']) {
      await tester.tap(find.byTooltip(kind));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Call'));
      await tester.pumpAndSettle();
      final request = jsonDecode(
        (calls.last.arguments as Map)['call'] as String) as Map<String, dynamic>;
      expect(request['op'], 'start');
      expect(request['video'], kind == 'Video call');
      expect(request['channel'], 1);
    }

    expect(find.text('Type a message'), findsOneWidget);
    expect(find.byTooltip('Emoji'), findsOneWidget);
    await tester.tap(find.byTooltip('Attach'));
    await tester.pumpAndSettle();
    for (final label in ['Document', 'Gallery', 'Camera']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testPage('group info lists the members and opens their profile', (tester) async {
    await prepare(tester, groupPage);
    await tester.tap(find.text('Engineering'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupInfoPage), findsOneWidget);
    expect(find.text('Group · 2 members'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Exit group'), 200,
      scrollable: find.byType(Scrollable).first);
    expect(find.text('Admins & permissions'), findsOneWidget);
    expect(find.text('Add members'), findsOneWidget);
    await tester.tap(find.text('Test colleague'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Test colleague'), findsOneWidget);
    await tester.tap(find.text('View Test colleague'));
    await tester.pumpAndSettle();
    expect(find.text('Contact info'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
  });

  testPage('members who are not admins cannot change a group', (tester) async {
    await prepare(tester, const GroupInfoPage(narrow: ChannelNarrow(1)));
    await store.handleEvent(RealmUserUpdateEvent(id: 1,
      userId: eg.selfUser.userId, role: UserRole.member));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit name'), findsNothing);
    expect(find.text('Add members'), findsNothing);
    expect(find.text('Admins & permissions'), findsNothing);
  });

  testPage('the own name is saved as typed', (tester) async {
    await prepare(tester, ProfilePage(userId: eg.selfUser.userId));
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Sam Lee');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent.single.$1, 'PATCH settings');
    expect(sent.single.$2, {'full_name': 'Sam Lee'});
  });

  test('previews', () {
    String preview(String html) => messagePreview(eg.streamMessage(content: html));
    expect(preview('<p>Hello <strong>you</strong></p>'), 'Hello you');
    expect(preview('$quoteOf11<p>My answer</p>'), 'My answer');
    expect(preview(messages[2].content), 'News from far away');
    expect(preview('<p><a href="/user_uploads/1/a/plan.pdf">plan.pdf</a></p>'),
      '📎 plan.pdf');
    expect(forwardedMarkdown('Hi @**Ann|5** and @*team*'),
      '\u{21AA} *Forwarded*\n\nHi @_**Ann|5** and @_*team*');
  });
}
