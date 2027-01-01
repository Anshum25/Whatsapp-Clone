// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: constant_identifier_names, unnecessary_cast

part of 'meeting.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Meeting _$MeetingFromJson(Map<String, dynamic> json) => Meeting(
  id: (json['id'] as num).toInt(),
  organizerId: (json['organizer_id'] as num).toInt(),
  channelId: (json['stream_id'] as num?)?.toInt(),
  title: json['title'] as String,
  description: json['description'] as String,
  isVideo: json['is_video'] as bool,
  status: $enumDecode(_$MeetingStatusEnumMap, json['status']),
  startTime: (json['start_time'] as num).toInt(),
  durationMinutes: (json['duration_minutes'] as num).toInt(),
  repeat: $enumDecode(_$MeetingRepeatEnumMap, json['repeat']),
  timezone: json['timezone'] as String,
  opensAt: (json['opens_at'] as num).toInt(),
  closesAt: (json['closes_at'] as num).toInt(),
  invitees: (json['invitees'] as List<dynamic>)
      .map((e) => MeetingInvitee.fromJson(e as Map<String, dynamic>))
      .toList(),
);

Map<String, dynamic> _$MeetingToJson(Meeting instance) => <String, dynamic>{
  'id': instance.id,
  'organizer_id': instance.organizerId,
  'stream_id': instance.channelId,
  'title': instance.title,
  'description': instance.description,
  'is_video': instance.isVideo,
  'status': instance.status,
  'start_time': instance.startTime,
  'duration_minutes': instance.durationMinutes,
  'repeat': instance.repeat,
  'timezone': instance.timezone,
  'opens_at': instance.opensAt,
  'closes_at': instance.closesAt,
  'invitees': instance.invitees,
};

const _$MeetingStatusEnumMap = {
  MeetingStatus.scheduled: 'scheduled',
  MeetingStatus.canceled: 'canceled',
  MeetingStatus.ended: 'ended',
};

const _$MeetingRepeatEnumMap = {
  MeetingRepeat.never: 'never',
  MeetingRepeat.daily: 'daily',
  MeetingRepeat.weekdays: 'weekdays',
  MeetingRepeat.weekly: 'weekly',
  MeetingRepeat.monthly: 'monthly',
};

MeetingInvitee _$MeetingInviteeFromJson(Map<String, dynamic> json) =>
    MeetingInvitee(
      userId: (json['user_id'] as num).toInt(),
      response: $enumDecode(_$MeetingResponseEnumMap, json['response']),
      invitedDirectly: json['invited_directly'] as bool,
    );

Map<String, dynamic> _$MeetingInviteeToJson(MeetingInvitee instance) =>
    <String, dynamic>{
      'user_id': instance.userId,
      'response': instance.response,
      'invited_directly': instance.invitedDirectly,
    };

const _$MeetingResponseEnumMap = {
  MeetingResponse.accepted: 'accepted',
  MeetingResponse.maybe: 'maybe',
  MeetingResponse.pending: 'pending',
  MeetingResponse.declined: 'declined',
};
