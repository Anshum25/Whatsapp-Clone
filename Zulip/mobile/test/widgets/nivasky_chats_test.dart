import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:zulip/widgets/home.dart';
import 'package:zulip/notifications/android_display.dart';
import 'package:zulip/widgets/icons.dart';

import 'package:zulip/widgets/message_list.dart';

import '../api/fake_api.dart';
import '../model/test_store.dart';
import '../example_data.dart' as eg;
import '../model/binding.dart';
import 'test_app.dart';

void main() {
  TestZulipBinding.ensureInitialized();
  for (final width in [390.0, 1100.0]) {
    testWidgets('NIVASKY chat list at $width', (tester) async {
      addTearDown(testBinding.reset);
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final teammate = eg.user(userId: 56, fullName: 'Test colleague');
      final sub = eg.subscription(eg.stream(streamId: 1, name: 'Engineering'));
      await testBinding.globalStore.add(
        eg.selfAccount,
        eg.initialSnapshot(
          realmUsers: [eg.selfUser, teammate],
          subscriptions: [sub],
          streams: [sub],
        ),
      );
      final store = await testBinding.globalStore.perAccount(eg.selfAccount.id);
      await store.addMessages([
        eg.dmMessage(id: 5, from: eg.selfUser, to: [teammate]),
      ]);
      await tester.pumpWidget(
        TestZulipApp(accountId: eg.selfAccount.id, child: const HomePage()),
      );
      await tester.pumpAndSettle();
      expect(find.text('NIVASKY'), findsOneWidget);
      final incoming = eg.dmMessage(id: 44, from: teammate, to: [eg.selfUser], flags: []);
      AndroidNotificationDisplayManager.liveMessage(store, incoming);
      await tester.pumpAndSettle();
      expect(testBinding.androidNotificationHost.activeNotifications, isNotEmpty);
      AndroidNotificationDisplayManager.liveRead(store.account, [44]);
      await tester.pumpAndSettle();
      expect(testBinding.androidNotificationHost.activeNotifications, isEmpty);
      expect(find.text('Engineering'), findsOneWidget);
      expect(
        find.text('Select a chat to start messaging'),
        width >= 850 ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.byTooltip('Profile and settings'));
      await tester.pumpAndSettle();
      expect(find.text('Change profile picture'), findsOneWidget);
      expect(find.text('Edit display name'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Direct'));
      await tester.pumpAndSettle();
      expect(find.text('Engineering'), findsNothing);
      expect(find.text('Test colleague'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Groups'));
      await tester.pumpAndSettle();
      expect(find.text('Engineering'), findsOneWidget);
      expect(find.text('Test colleague'), findsNothing);
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump();
      expect(find.text('Engineering'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      (store.connection as FakeApiConnection).prepare(
        json: eg
            .newestGetMessagesResult(
              foundOldest: true,
              messages: [
                eg.streamMessage(
                  id: 11,
                  stream: sub,
                  sender: teammate,
                  topic: 'Old subject A',
                  content: '<p>First line</p>',
                ),
                eg.streamMessage(
                  id: 12,
                  stream: sub,
                  sender: teammate,
                  topic: 'Old subject B',
                  content: '<p>Next line</p>',
                ),
              ],
            )
            .toJson(),
      );

      await tester.tap(find.text('Engineering'));
      await tester.pumpAndSettle();
      expect(find.byType(MessageListPage), findsOneWidget);
      expect(find.byType(MessageItem), findsNWidgets(2));
      expect(find.byType(StreamMessageRecipientHeader), findsNothing);
      expect(find.byIcon(ZulipIcons.topics), findsNothing);
      expect(find.byTooltip('Emoji'), findsOneWidget);
      expect(find.byTooltip('Attach'), findsOneWidget);
      expect(find.byIcon(ZulipIcons.send), findsOneWidget);
      expect(find.text('Type a message'), findsOneWidget);
      (store.connection as FakeApiConnection).prepare(json: {
        'subscribers': [teammate.userId, eg.selfUser.userId],
      });
      await tester.tap(find.byTooltip('Group info and members'));
      await tester.pumpAndSettle();
      expect(find.text('2 members'), findsOneWidget);
      expect(find.text('Admins & permissions'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      const bridge = MethodChannel('nivasky/lan');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
        calls.add(call);
        return true;
      });
      for (final kind in ['Voice call', 'Video call']) {
        await tester.tap(find.byTooltip(kind));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Call'));
        await tester.pumpAndSettle();
        final request = jsonDecode((calls.last.arguments as Map)['call'] as String) as Map<String, dynamic>;
        expect(request['op'], 'start');
        expect(request['video'], kind == 'Video call');
        expect(request['channel'], 1);
      }
      expect(find.text('Type a message'), findsOneWidget);
      await tester.tap(find.byTooltip('Attach'));
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsAtLeastNWidgets(3));
      expect(
        find.text('NIVASKY'),
        width >= 850 ? findsOneWidget : findsNothing,
      );
    });
  }
}
