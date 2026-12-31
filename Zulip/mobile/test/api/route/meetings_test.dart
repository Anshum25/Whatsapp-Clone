import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:zulip/api/model/meeting.dart';
import 'package:zulip/api/route/meetings.dart';

import '../../example_data.dart' as eg;
import '../../stdlib_checks.dart';
import '../fake_api.dart';

void main() {
  test('getMeetings', () {
    return FakeApiConnection.with_((connection) async {
      final meeting = eg.meeting(id: 7, channel: eg.stream(streamId: 12),
        repeat: MeetingRepeat.weekdays,
        invitees: [eg.meetingInvitee(userId: 5, response: MeetingResponse.maybe)]);
      connection.prepare(json: GetMeetingsResult(meetings: [meeting]).toJson());
      final result = await getMeetings(connection);
      check(connection.takeRequests()).single.isA<http.Request>()
        ..method.equals('GET')
        ..url.path.equals('/api/v1/meetings');
      check(jsonEncode(result.meetings.single)).equals(jsonEncode(meeting));
      check(jsonDecode(jsonEncode(meeting)) as Map<String, dynamic>)
        ..['stream_id'].equals(12)
        ..['repeat'].equals('weekdays');
    });
  });

  group('createMeeting', () {
    Future<Map<String, String>> takeBodyFields(FakeApiConnection connection, {
      required int? startTime,
      required int? channelId,
    }) async {
      connection.prepare(json: MeetingResult(meeting: eg.meeting()).toJson());
      await createMeeting(connection,
        title: 'Plan', description: 'Notes', isVideo: false,
        startTime: startTime, durationMinutes: 45,
        repeat: MeetingRepeat.weekly, timezone: 'Asia/Kolkata',
        channelId: channelId, inviteeIds: [3, 4]);
      final request = connection.takeRequests().single as http.Request;
      check(request)
        ..method.equals('POST')
        ..url.path.equals('/api/v1/meetings');
      return request.bodyFields;
    }

    const commonFields = {
      'title': 'Plan',
      'description': 'Notes',
      'is_video': 'false',
      'duration_minutes': '45',
      'repeat': 'weekly',
      'timezone': 'Asia/Kolkata',
      'invitee_ids': '[3,4]',
    };

    test('scheduled, with a group', () {
      return FakeApiConnection.with_((connection) async {
        check(await takeBodyFields(connection, startTime: 1800000000, channelId: 12))
          .deepEquals({...commonFields, 'start_time': '1800000000', 'stream_id': '12'});
      });
    });

    test('starting now, without a group', () {
      return FakeApiConnection.with_((connection) async {
        check(await takeBodyFields(connection, startTime: null, channelId: null))
          .deepEquals(commonFields);
      });
    });
  });

  test('updateMeeting omits the time if unchanged', () {
    return FakeApiConnection.with_((connection) async {
      connection.prepare(json: MeetingResult(meeting: eg.meeting()).toJson());
      await updateMeeting(connection, meetingId: 7,
        title: 'Plan', description: '', isVideo: true,
        startTime: null, durationMinutes: 30,
        repeat: MeetingRepeat.never, timezone: null, inviteeIds: []);
      check(connection.takeRequests()).single.isA<http.Request>()
        ..method.equals('PATCH')
        ..url.path.equals('/api/v1/meetings/7')
        ..bodyFields.deepEquals({
          'title': 'Plan',
          'description': '',
          'is_video': 'true',
          'duration_minutes': '30',
          'repeat': 'never',
          'invitee_ids': jsonEncode(<int>[]),
        });
    });
  });

  test('cancelMeeting, endMeeting, respondToMeeting, joinMeeting', () {
    return FakeApiConnection.with_((connection) async {
      connection.prepare(json: {});
      await cancelMeeting(connection, meetingId: 7, onlyNext: true);
      connection.prepare(json: {});
      await endMeeting(connection, meetingId: 7);
      connection.prepare(json: {});
      await respondToMeeting(connection, meetingId: 7, response: MeetingResponse.declined);
      connection.prepare(json: JoinMeetingResult(url: 'https://call.example/room').toJson());
      final result = await joinMeeting(connection, meetingId: 7);

      check(result.url).equals('https://call.example/room');
      check([
        for (final request in connection.takeRequests().cast<http.Request>())
          (request.method, request.url.path, request.body),
      ]).deepEquals([
        ('POST', '/api/v1/meetings/7/cancel', 'only_next=true'),
        ('POST', '/api/v1/meetings/7/end', ''),
        ('POST', '/api/v1/meetings/7/response', 'response=declined'),
        ('POST', '/api/v1/meetings/7/join', ''),
      ]);
    });
  });
}
