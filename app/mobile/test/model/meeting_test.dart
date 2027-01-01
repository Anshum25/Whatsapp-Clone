import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:zulip/api/model/events.dart';
import 'package:zulip/api/model/meeting.dart';
import 'package:zulip/api/route/meetings.dart';
import 'package:zulip/model/meeting.dart';
import 'package:zulip/model/store.dart';

import '../api/fake_api.dart';
import '../example_data.dart' as eg;
import '../fake_async.dart';
import 'binding.dart';
import 'test_store.dart';

void main() {
  TestZulipBinding.ensureInitialized();

  late PerAccountStore store;
  late FakeApiConnection connection;
  late Meetings meetings;
  late int notifiedCount;

  void prepare() {
    store = eg.store();
    connection = store.connection as FakeApiConnection;
    meetings = store.meetings;
    notifiedCount = 0;
    meetings.addListener(() => notifiedCount++);
  }

  void prepareFetch(List<Meeting> result, {Duration delay = Duration.zero}) {
    connection.prepare(delay: delay,
      json: GetMeetingsResult(meetings: result).toJson());
  }

  void checkFetchCount(int expected) {
    check(connection.takeRequests().whereType<http.Request>()
      .where((request) => request.url.path == '/api/v1/meetings'))
      .length.equals(expected);
  }

  group('fetchMeetings', () {
    test('fetches once', () => awaitFakeAsync((async) async {
      prepare();
      check(meetings).isLoaded.isFalse();
      prepareFetch([eg.meeting(id: 7)], delay: const Duration(seconds: 1));
      await Future.wait([meetings.fetchMeetings(), meetings.fetchMeetings()]);
      await meetings.fetchMeetings();
      checkFetchCount(1);
      check(meetings).isLoaded.isTrue();
      check(meetings.getMeeting(7)).isNotNull();
      check(notifiedCount).equals(1);
    }));

    test('can be retried after an error', () => awaitFakeAsync((async) async {
      prepare();
      connection.prepare(httpException: http.ClientException('no network'));
      await check(meetings.fetchMeetings()).throws<Object>();
      check(meetings).isLoaded.isFalse();

      prepareFetch([]);
      await meetings.fetchMeetings();
      check(meetings).isLoaded.isTrue();
    }));

    test('fetches again if an event arrives meanwhile', () => awaitFakeAsync((async) async {
      prepare();
      prepareFetch([eg.meeting(id: 7, title: 'old')], delay: const Duration(seconds: 2));
      final future = meetings.fetchMeetings();
      async.elapse(const Duration(seconds: 1));
      await store.handleEvent(MeetingUpdateEvent(id: 1,
        meeting: eg.meeting(id: 7, title: 'new')));
      prepareFetch([eg.meeting(id: 7, title: 'new')]);
      await future;
      checkFetchCount(2);
      check(meetings.getMeeting(7)!.title).equals('new');
    }));

    test('store disposed meanwhile', () => awaitFakeAsync((async) async {
      prepare();
      prepareFetch([], delay: const Duration(seconds: 1));
      final future = meetings.fetchMeetings();
      store.dispose();
      await future;
      check(notifiedCount).equals(0);
    }));
  });

  test('events', () => awaitFakeAsync((async) async {
    prepare();
    await store.handleEvent(MeetingUpdateEvent(id: 1, meeting: eg.meeting(id: 7, title: 'a')));
    check(meetings.getMeeting(7)!.title).equals('a');
    await store.handleEvent(MeetingUpdateEvent(id: 1, meeting: eg.meeting(id: 7, title: 'b')));
    check(meetings.getMeeting(7)!.title).equals('b');
    await store.handleEvent(MeetingRemoveEvent(id: 1, meetingId: 7));
    check(meetings.getMeeting(7)).isNull();
    check(notifiedCount).equals(3);
  }));

  test('events parse from JSON', () {
    final meeting = eg.meeting(id: 7);
    final meetingJson = jsonDecode(jsonEncode(meeting)) as Map<String, dynamic>;
    check(Event.fromJson({'id': 1, 'type': 'meeting', 'op': 'update',
      'meeting': meetingJson})).isA<MeetingUpdateEvent>()
      .has((e) => jsonEncode(e.meeting), 'meeting').equals(jsonEncode(meeting));
    check(Event.fromJson({'id': 1, 'type': 'meeting', 'op': 'remove', 'meeting_id': 7}))
      .isA<MeetingRemoveEvent>().has((e) => e.meetingId, 'meetingId').equals(7);
    check(Event.fromJson({'id': 1, 'type': 'meeting', 'op': 'future'}))
      .isA<UnexpectedEvent>();
  });

  group('subscription changes', () {
    test('refetch once loaded', () => awaitFakeAsync((async) async {
      prepare();
      prepareFetch([]);
      await meetings.fetchMeetings();
      checkFetchCount(1);

      final channel = eg.stream();
      await store.addStream(channel);
      prepareFetch([eg.meeting(id: 7, channel: channel, invitees: [])]);
      await store.addSubscription(eg.subscription(channel));
      async.elapse(Duration.zero);
      checkFetchCount(1);
      check(meetings.getMeeting(7)).isNotNull();

      connection.prepare(httpException: http.ClientException('no network'));
      await store.handleEvent(SubscriptionRemoveEvent(id: 1, channelIds: [channel.streamId]));
      async.elapse(Duration.zero);
      checkFetchCount(1);
    }));

    test('do nothing if not loaded', () => awaitFakeAsync((async) async {
      prepare();
      final channel = eg.stream();
      await store.addStream(channel);
      await store.addSubscription(eg.subscription(channel));
      async.elapse(Duration.zero);
      checkFetchCount(0);
    }));
  });

  test('selfResponse', () {
    prepare();
    check(meetings.selfResponse(eg.meeting(organizerId: eg.selfUser.userId, invitees: [])))
      .equals(MeetingResponse.accepted);
    check(meetings.selfResponse(eg.meeting(
      invitees: [eg.meetingInvitee(response: MeetingResponse.declined)])))
      .equals(MeetingResponse.declined);
    check(meetings.selfResponse(eg.meeting(invitees: [])))
      .equals(MeetingResponse.pending);
  });

  test('sections and needsResponse', () => awaitFakeAsync((async) async {
    prepare();
    // Noon, so that a few hours either way are on the same day.
    final noon = DateTime(2026, 3, 4, 12).millisecondsSinceEpoch ~/ 1000;
    const hour = 60 * 60;
    final list = [
      eg.meeting(id: 1, startTime: noon + 48 * hour),
      eg.meeting(id: 2, startTime: noon + 3 * hour),
      eg.meeting(id: 3, startTime: noon + 5 * 60),
      eg.meeting(id: 4, startTime: noon - 2 * hour),
      eg.meeting(id: 5, startTime: noon + 24 * hour, status: MeetingStatus.canceled),
      eg.meeting(id: 6, startTime: noon + 24 * hour),
      // Past its planned end, though people can still join.
      eg.meeting(id: 8, startTime: noon - hour, durationMinutes: 30),
    ];
    prepareFetch(list);
    await meetings.fetchMeetings();

    check(meetings.sections(noon)
      .map((section, list) => MapEntry(section, list.map((m) => m.id).toList())))
      .deepEquals({
        MeetingSection.live: [3],
        MeetingSection.today: [2],
        MeetingSection.upcoming: [6, 1],
        MeetingSection.past: [5, 8, 4],
      });
    check(list[6].isOpen(noon)).isTrue();
    check(list.where((meeting) => meetings.needsResponse(meeting, noon)).map((m) => m.id))
      .deepEquals([1, 2, 3, 6]);
  }));
}

extension on Subject<Meetings> {
  Subject<bool> get isLoaded => has((x) => x.isLoaded, 'isLoaded');
}
