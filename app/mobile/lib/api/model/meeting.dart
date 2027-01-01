import 'package:json_annotation/json_annotation.dart';

part 'meeting.g.dart';

/// A meeting that the self-user organizes or is invited to.
///
/// This is specific to NIVASKY servers.  For the server's description,
/// see the `Meeting` schema in `web-server/zerver/openapi/zulip.yaml`.
@JsonSerializable(fieldRename: FieldRename.snake)
class Meeting {
  final int id;
  final int organizerId;
  @JsonKey(name: 'stream_id')
  final int? channelId;
  final String title;
  final String description;
  final bool isVideo;
  final MeetingStatus status;

  /// A Unix timestamp, in seconds.
  final int startTime;
  final int durationMinutes;
  final MeetingRepeat repeat;
  final String timezone;

  /// When people can start to join, as a Unix timestamp in seconds.
  final int opensAt;

  /// When people can no longer join, as a Unix timestamp in seconds.
  ///
  /// This is some time after the planned end.
  final int closesAt;

  /// The people invited directly, and the members of the invited channel
  /// who have responded.  This does not include the organizer.
  final List<MeetingInvitee> invitees;

  Meeting({
    required this.id,
    required this.organizerId,
    required this.channelId,
    required this.title,
    required this.description,
    required this.isVideo,
    required this.status,
    required this.startTime,
    required this.durationMinutes,
    required this.repeat,
    required this.timezone,
    required this.opensAt,
    required this.closesAt,
    required this.invitees,
  });

  factory Meeting.fromJson(Map<String, dynamic> json) => _$MeetingFromJson(json);

  Map<String, dynamic> toJson() => _$MeetingToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class MeetingInvitee {
  final int userId;
  final MeetingResponse response;
  final bool invitedDirectly;

  MeetingInvitee({
    required this.userId,
    required this.response,
    required this.invitedDirectly,
  });

  factory MeetingInvitee.fromJson(Map<String, dynamic> json) => _$MeetingInviteeFromJson(json);

  Map<String, dynamic> toJson() => _$MeetingInviteeToJson(this);
}

@JsonEnum(alwaysCreate: true)
enum MeetingStatus {
  scheduled,
  canceled,
  ended;

  String toJson() => _$MeetingStatusEnumMap[this]!;
}

@JsonEnum(alwaysCreate: true)
enum MeetingRepeat {
  never,
  daily,
  weekdays,
  weekly,
  monthly;

  String toJson() => _$MeetingRepeatEnumMap[this]!;
}

@JsonEnum(alwaysCreate: true)
enum MeetingResponse {
  accepted,
  maybe,
  pending,
  declined;

  String toJson() => _$MeetingResponseEnumMap[this]!;
}
