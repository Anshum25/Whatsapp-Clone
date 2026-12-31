import 'package:json_annotation/json_annotation.dart';

import '../core.dart';
import '../model/meeting.dart';

part 'meetings.g.dart';

// These endpoints are specific to NIVASKY servers.
// See `web-server/zerver/views/meetings.py`.

/// Get the recent and upcoming meetings that the self-user can see.
Future<GetMeetingsResult> getMeetings(ApiConnection connection) {
  return connection.get('getMeetings', GetMeetingsResult.fromJson, 'meetings', {});
}

@JsonSerializable(fieldRename: FieldRename.snake)
class GetMeetingsResult {
  final List<Meeting> meetings;

  GetMeetingsResult({required this.meetings});

  factory GetMeetingsResult.fromJson(Map<String, dynamic> json) =>
    _$GetMeetingsResultFromJson(json);

  Map<String, dynamic> toJson() => _$GetMeetingsResultToJson(this);
}

/// Create a meeting.
///
/// If `startTime` is null, the meeting starts now.
Future<MeetingResult> createMeeting(ApiConnection connection, {
  required String title,
  required String description,
  required bool isVideo,
  required int? startTime,
  required int durationMinutes,
  required MeetingRepeat repeat,
  required String timezone,
  required int? channelId,
  required List<int> inviteeIds,
}) {
  return connection.post('createMeeting', MeetingResult.fromJson, 'meetings', {
    'title': RawParameter(title),
    'description': RawParameter(description),
    'is_video': isVideo,
    'start_time': ?startTime,
    'duration_minutes': durationMinutes,
    'repeat': RawParameter(repeat.toJson()),
    'timezone': RawParameter(timezone),
    'stream_id': ?channelId,
    'invitee_ids': inviteeIds,
  });
}

/// Change a meeting.
///
/// Fields that are null stay the same.
/// The `timezone` applies only together with a new `startTime`.
Future<MeetingResult> updateMeeting(ApiConnection connection, {
  required int meetingId,
  required String title,
  required String description,
  required bool isVideo,
  required int? startTime,
  required int durationMinutes,
  required MeetingRepeat repeat,
  required String? timezone,
  required List<int> inviteeIds,
}) {
  return connection.patch('updateMeeting', MeetingResult.fromJson, 'meetings/$meetingId', {
    'title': RawParameter(title),
    'description': RawParameter(description),
    'is_video': isVideo,
    'start_time': ?startTime,
    'duration_minutes': durationMinutes,
    'repeat': RawParameter(repeat.toJson()),
    if (timezone != null) 'timezone': RawParameter(timezone),
    'invitee_ids': inviteeIds,
  });
}

@JsonSerializable(fieldRename: FieldRename.snake)
class MeetingResult {
  final Meeting meeting;

  MeetingResult({required this.meeting});

  factory MeetingResult.fromJson(Map<String, dynamic> json) =>
    _$MeetingResultFromJson(json);

  Map<String, dynamic> toJson() => _$MeetingResultToJson(this);
}

/// Cancel a meeting.
///
/// With `onlyNext`, a repeating meeting skips just its next occurrence.
Future<void> cancelMeeting(ApiConnection connection, {
  required int meetingId,
  required bool onlyNext,
}) {
  return connection.post('cancelMeeting', (_) {}, 'meetings/$meetingId/cancel', {
    'only_next': onlyNext,
  });
}

/// Mark a meeting as finished, so that nobody else can join.
Future<void> endMeeting(ApiConnection connection, {required int meetingId}) {
  return connection.post('endMeeting', (_) {}, 'meetings/$meetingId/end', {});
}

/// Answer an invitation.
Future<void> respondToMeeting(ApiConnection connection, {
  required int meetingId,
  required MeetingResponse response,
}) {
  assert(response != MeetingResponse.pending);
  return connection.post('respondToMeeting', (_) {}, 'meetings/$meetingId/response', {
    'response': RawParameter(response.toJson()),
  });
}

/// Get the address of the call, which the server gives only while
/// the meeting is open.
Future<JoinMeetingResult> joinMeeting(ApiConnection connection, {required int meetingId}) {
  return connection.post('joinMeeting', JoinMeetingResult.fromJson, 'meetings/$meetingId/join', {});
}

@JsonSerializable(fieldRename: FieldRename.snake)
class JoinMeetingResult {
  final String url;

  JoinMeetingResult({required this.url});

  factory JoinMeetingResult.fromJson(Map<String, dynamic> json) =>
    _$JoinMeetingResultFromJson(json);

  Map<String, dynamic> toJson() => _$JoinMeetingResultToJson(this);
}
