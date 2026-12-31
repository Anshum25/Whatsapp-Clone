// GENERATED CODE - DO NOT MODIFY BY HAND

// ignore_for_file: constant_identifier_names, unnecessary_cast

part of 'meetings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GetMeetingsResult _$GetMeetingsResultFromJson(Map<String, dynamic> json) =>
    GetMeetingsResult(
      meetings: (json['meetings'] as List<dynamic>)
          .map((e) => Meeting.fromJson(e as Map<String, dynamic>))
          .toList(),
    );

Map<String, dynamic> _$GetMeetingsResultToJson(GetMeetingsResult instance) =>
    <String, dynamic>{'meetings': instance.meetings};

MeetingResult _$MeetingResultFromJson(Map<String, dynamic> json) =>
    MeetingResult(
      meeting: Meeting.fromJson(json['meeting'] as Map<String, dynamic>),
    );

Map<String, dynamic> _$MeetingResultToJson(MeetingResult instance) =>
    <String, dynamic>{'meeting': instance.meeting};

JoinMeetingResult _$JoinMeetingResultFromJson(Map<String, dynamic> json) =>
    JoinMeetingResult(url: json['url'] as String);

Map<String, dynamic> _$JoinMeetingResultToJson(JoinMeetingResult instance) =>
    <String, dynamic>{'url': instance.url};
