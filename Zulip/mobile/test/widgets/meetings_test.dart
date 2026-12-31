import 'package:checks/checks.dart';
import 'package:flutter_checks/flutter_checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:zulip/api/model/events.dart';
import 'package:zulip/api/model/meeting.dart';
import 'package:zulip/api/model/model.dart';
import 'package:zulip/api/route/meetings.dart';
import 'package:zulip/model/content.dart';
import 'package:zulip/model/store.dart';
import 'package:zulip/widgets/content.dart';
import 'package:zulip/widgets/home.dart';
import 'package:zulip/widgets/meetings.dart';

import '../api/fake_api.dart';
import '../example_data.dart' as eg;
import '../model/binding.dart';
import '../stdlib_checks.dart';
import '../test_images.dart';
import 'dialog_checks.dart';
import 'test_app.dart';

void main() {
  TestZulipBinding.ensureInitialized();

  late PerAccountStore store;
  late FakeApiConnection connection;

  Future<void> prepare(WidgetTester tester, Widget page, {
    List<Meeting>? meetings,
    User? selfUser,
    List<ZulipStream> channels = const [],
  }) async {
    addTearDown(testBinding.reset);
    prepareBoringImageHttpClient();
    selfUser ??= eg.selfUser;
    final account = eg.account(user: selfUser);
    await testBinding.globalStore.add(account, eg.initialSnapshot(
      realmUsers: [selfUser, eg.otherUser, eg.thirdUser],
      streams: channels,
      subscriptions: [for (final channel in channels) eg.subscription(channel)]));
    store = await testBinding.globalStore.perAccount(account.id);
    connection = store.connection as FakeApiConnection;
    if (meetings != null) {
      connection.prepare(json: GetMeetingsResult(meetings: meetings).toJson());
    }
    await tester.pumpWidget(TestZulipApp(accountId: account.id, child: page));
    await tester.pumpAndSettle();
    debugNetworkImageHttpClientProvider = null;
  }

  int now() => testBinding.utcNow().millisecondsSinceEpoch ~/ 1000;

  /// A meeting tomorrow.
  Meeting laterMeeting({User? organizer, String? title, String? description,
      MeetingRepeat? repeat, int? durationMinutes, List<MeetingInvitee>? invitees}) =>
    eg.meeting(id: 7, organizerId: organizer?.userId, title: title,
      description: description, repeat: repeat, durationMinutes: durationMinutes,
      startTime: now() + 24 * 3600, invitees: invitees);

  Meeting openMeeting({List<MeetingInvitee>? invitees, String? title}) =>
    eg.meeting(id: 7, title: title, startTime: now() - 60, invitees: invitees);

  final findJoin = find.widgetWithText(FilledButton, 'Join');

  group('MeetingsPageBody', () {
    testWidgets('fetches only when the tab is opened', (tester) async {
      await prepare(tester, const HomePage());
      check(connection.takeRequests().where((r) => r.url.path.endsWith('/meetings'))).isEmpty();

      connection.prepare(json: GetMeetingsResult(meetings: [
        laterMeeting(title: 'Quarterly plan')]).toJson());
      await tester.tap(find.byIcon(Icons.event).last);
      await tester.pumpAndSettle();
      check(find.text('Quarterly plan')).findsOne();
    });

    testWidgets('error, then retry', (tester) async {
      await prepare(tester, const HomePage());
      connection.prepare(httpException: http.ClientException('no network'));
      await tester.tap(find.byIcon(Icons.event).last);
      await tester.pumpAndSettle();
      check(find.text('Could not load your meetings.')).findsOne();

      connection.prepare(json: GetMeetingsResult(meetings: []).toJson());
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      check(find.text('No meetings yet')).findsOne();
    });

    testWidgets('list, and live updates', (tester) async {
      await prepare(tester, const Scaffold(body: MeetingsPageBody(isShown: true)), meetings: [
        openMeeting(title: 'Live one'),
        eg.meeting(id: 8, title: 'Later one', startTime: now() + 72 * 3600),
      ]);
      check(find.text('Now')).findsOne();
      check(find.text('Upcoming')).findsOne();
      check(findJoin).findsOne();
      check(find.text('New')).findsOne();

      await store.handleEvent(MeetingUpdateEvent(id: 1, meeting: eg.meeting(
        id: 8, title: 'Renamed', startTime: now() + 72 * 3600,
        invitees: [eg.meetingInvitee(response: MeetingResponse.accepted)])));
      await tester.pump();
      check(find.text('Later one')).findsNothing();
      check(find.text('Renamed')).findsOne();
      check(find.text('New')).findsNothing();
    });

    testWidgets('join', (tester) async {
      await prepare(tester, const Scaffold(body: MeetingsPageBody(isShown: true)),
        meetings: [openMeeting()]);
      connection.takeRequests();
      connection.prepare(json: JoinMeetingResult(url: 'https://call.example/room').toJson());
      await tester.tap(findJoin);
      await tester.pumpAndSettle();
      check(connection.takeRequests()).single.isA<http.Request>()
        .url.path.equals('/api/v1/meetings/7/join');
      check(testBinding.takeLaunchUrlCalls()).single
        .has((call) => call.url, 'url').equals(Uri.parse('https://call.example/room'));
    });

    testWidgets('join fails', (tester) async {
      await prepare(tester, const Scaffold(body: MeetingsPageBody(isShown: true)),
        meetings: [openMeeting()]);
      connection.prepare(apiException: eg.apiBadRequest(message: 'This meeting is over.'));
      await tester.tap(findJoin);
      await tester.pumpAndSettle();
      checkErrorDialog(tester,
        expectedTitle: 'Could not join meeting', expectedMessage: 'This meeting is over.');
      check(testBinding.takeLaunchUrlCalls()).isEmpty();
    });
  });

  group('MeetingCard', () {
    const html = '<p><a href="#meetings/7">Plan</a> '
      '<time datetime="2027-01-04T04:00:00Z">Mon, Jan 4 2027, 04:00 AM UTC</time></p>';

    Widget content(String html) => Scaffold(body: SingleChildScrollView(
      child: MessageContent(message: eg.streamMessage(content: html),
        content: parseContent(html))));

    testWidgets('shown in a message; answer the invitation', (tester) async {
      await prepare(tester, content(html), meetings: [laterMeeting(title: 'Live title')]);
      check(find.byType(MeetingCard)).findsOne();
      check(find.text('Live title')).findsOne();
      check(find.byType(GlobalTime)).findsNothing();
      check(findJoin).findsNothing();

      connection.takeRequests();
      connection.prepare(json: {});
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      check(connection.takeRequests()).single.isA<http.Request>()
        ..url.path.equals('/api/v1/meetings/7/response')
        ..bodyFields.deepEquals({'response': 'accepted'});

      await store.handleEvent(MeetingUpdateEvent(id: 1, meeting: laterMeeting(
        invitees: [eg.meetingInvitee(response: MeetingResponse.accepted)])));
      await tester.pump();
      check(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Accept')).selected)
        .isTrue();
      check(find.text('2 going')).findsOne();
    });

    testWidgets('original text if the meeting is unknown', (tester) async {
      await prepare(tester, content(html), meetings: []);
      check(find.byType(GlobalTime)).findsOne();
    });

    testWidgets('an ordinary link to a meeting stays a link', (tester) async {
      await prepare(tester, content('<p>See <a href="#meetings/7">Plan</a></p>'));
      check(find.byType(MeetingCard)).findsNothing();
      check(connection.takeRequests().where((r) => r.url.path.endsWith('/meetings'))).isEmpty();
    });
  });

  group('MeetingDetailsPage', () {
    testWidgets('unknown meeting', (tester) async {
      await prepare(tester, const MeetingDetailsPage(meetingId: 7), meetings: []);
      check(find.text('This meeting does not exist, or you are not invited to it.')).findsOne();
    });

    testWidgets('an invited person cannot change it', (tester) async {
      await prepare(tester, const MeetingDetailsPage(meetingId: 7),
        meetings: [laterMeeting(description: 'Bring numbers.')]);
      check(find.text('Bring numbers.')).findsOne();
      check(find.text('Accept')).findsOne();
      check(find.text('Copy meeting link')).findsOne();
      check(find.text('Edit or reschedule')).findsNothing();
      check(find.text('Cancel meeting')).findsNothing();
    });

    testWidgets('an administrator can change it', (tester) async {
      await prepare(tester, const MeetingDetailsPage(meetingId: 7),
        selfUser: eg.user(role: UserRole.administrator),
        meetings: [laterMeeting()]);
      check(find.text('Edit or reschedule')).findsOne();
    });

    testWidgets('organizer cancels one repeat', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.reset);
      await prepare(tester, const MeetingDetailsPage(meetingId: 7), meetings: [
        laterMeeting(organizer: eg.selfUser, repeat: MeetingRepeat.daily,
          invitees: [eg.meetingInvitee(userId: eg.otherUser.userId)])]);
      check(find.text('Accept')).findsNothing();
      check(find.text('Every day')).findsOne();

      await tester.tap(find.text('Cancel only this meeting'));
      await tester.pumpAndSettle();
      final (actionButton, _) = checkSuggestedActionDialog(tester,
        expectedTitle: 'Cancel only this meeting?',
        expectedActionButtonText: 'Cancel only this meeting',
        expectDestructiveActionButton: true);
      connection.takeRequests();
      connection.prepare(json: {});
      await tester.tap(find.byWidget(actionButton));
      await tester.pumpAndSettle();
      check(connection.takeRequests()).single.isA<http.Request>()
        ..url.path.equals('/api/v1/meetings/7/cancel')
        ..bodyFields.deepEquals({'only_next': 'true'});
    });
  });

  group('MeetingFormPage', () {
    void useTallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 4000);
      addTearDown(tester.view.reset);
    }

    testWidgets('schedule with a chosen person', (tester) async {
      useTallView(tester);
      await prepare(tester, const MeetingFormPage(meeting: null, startNow: false));

      await tester.tap(find.text('Schedule meeting'));
      await tester.pumpAndSettle();
      final okButton = checkErrorDialog(tester, expectedTitle: 'Could not save meeting',
        expectedMessage: 'Invite at least one person or a group.');
      await tester.tap(find.byWidget(okButton));
      await tester.pumpAndSettle();

      prepareBoringImageHttpClient();
      await tester.tap(find.text('Nobody chosen'));
      await tester.pumpAndSettle();
      check(find.widgetWithText(CheckboxListTile, eg.selfUser.fullName)).findsNothing();
      await tester.tap(find.widgetWithText(CheckboxListTile, eg.otherUser.fullName));
      await tester.pump();
      await tester.tap(find.text('Done (1)'));
      await tester.pumpAndSettle();
      check(find.text(eg.otherUser.fullName)).findsOne();

      connection.prepare(json: MeetingResult(meeting: eg.meeting()).toJson());
      await tester.tap(find.text('Schedule meeting'));
      await tester.pumpAndSettle();
      check(connection.takeRequests()).last.isA<http.Request>()
        ..method.equals('POST')
        ..url.path.equals('/api/v1/meetings')
        ..bodyFields.which((fields) => fields
          ..containsKey('start_time')
          ..['timezone'].equals('Asia/Kolkata')
          ..['repeat'].equals('never')
          ..['invitee_ids'].equals('[${eg.otherUser.userId}]'));
      check(find.byType(MeetingFormPage)).findsNothing();
      debugNetworkImageHttpClientProvider = null;
    });

    testWidgets('start now with a group; broadcast channels are not offered', (tester) async {
      useTallView(tester);
      final group = eg.stream(name: 'Sales');
      await prepare(tester, const MeetingFormPage(meeting: null, startNow: true),
        channels: [group, eg.stream(name: 'News', isBroadcast: true)]);
      check(find.text('Date')).findsNothing();

      await tester.tap(find.text('No group'));
      await tester.pumpAndSettle();
      check(find.text('News')).findsNothing();
      await tester.tap(find.text('Sales').last);
      await tester.pumpAndSettle();

      connection.prepare(json: MeetingResult(meeting: eg.meeting(id: 7)).toJson());
      connection.prepare(json: JoinMeetingResult(url: 'https://call.example/room').toJson());
      await tester.tap(find.text('Start meeting'));
      await tester.pumpAndSettle();
      final requests = connection.takeRequests().cast<http.Request>();
      check(requests[requests.length - 2].bodyFields)
        ..not((fields) => fields.containsKey('start_time'))
        ..['stream_id'].equals('${group.streamId}');
      check(testBinding.takeLaunchUrlCalls()).length.equals(1);
    });

    testWidgets('edit, keeping the time', (tester) async {
      useTallView(tester);
      final meeting = laterMeeting(organizer: eg.selfUser, title: 'Old title',
        repeat: MeetingRepeat.weekly, durationMinutes: 50,
        invitees: [eg.meetingInvitee(userId: eg.otherUser.userId)]);
      await prepare(tester, MeetingFormPage(meeting: meeting, startNow: false));
      check(find.text('50 minutes')).findsOne();

      await tester.enterText(find.widgetWithText(TextField, 'Old title'), 'New title');
      connection.prepare(apiException: eg.apiBadRequest(message: 'This meeting is over.'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      checkErrorDialog(tester,
        expectedTitle: 'Could not save meeting', expectedMessage: 'This meeting is over.');
      // The form stays open, with what the user entered.
      check(find.text('New title')).findsOne();
      check(connection.takeRequests()).last.isA<http.Request>()
        ..method.equals('PATCH')
        ..bodyFields.which((fields) => fields
          ..['title'].equals('New title')
          ..['repeat'].equals('weekly')
          ..not((fields) => fields.containsKey('start_time'))
          ..not((fields) => fields.containsKey('timezone')));
    });
  });
}
