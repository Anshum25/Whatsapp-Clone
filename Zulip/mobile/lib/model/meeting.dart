import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../api/model/events.dart';
import '../api/model/meeting.dart';
import '../api/route/meetings.dart' as api;
import 'binding.dart';
import 'store.dart';

extension MeetingTimes on Meeting {
  int get endTime => startTime + durationMinutes * 60;

  bool isOver(int now) => status != MeetingStatus.scheduled || now >= closesAt;

  /// Whether people can join.
  bool isOpen(int now) => !isOver(now) && now >= opensAt;

  /// Whether the planned end has passed.
  ///
  /// People can still join for a while after that; see [isOver].
  bool isPast(int now) => isOver(now) || now >= endTime;
}

enum MeetingSection { live, today, upcoming, past }

/// The view-model for the meetings that the self-user can see.
///
/// Use [fetchMeetings] to first get them from the server.
/// After that, they are updated by events.
class Meetings extends PerAccountStoreBase with ChangeNotifier {
  Meetings({required super.core});

  final Map<int, Meeting> _meetings = {};

  /// Whether [fetchMeetings] has succeeded.
  bool get isLoaded => _isLoaded;
  bool _isLoaded = false;

  Future<void>? _fetching;

  /// Set when an event arrives that the data being fetched may not include.
  bool _isFetchOutdated = false;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static int currentTime() =>
    ZulipBinding.instance.utcNow().millisecondsSinceEpoch ~/ 1000;

  Meeting? getMeeting(int meetingId) => _meetings[meetingId];

  /// Get the meetings from the server, unless that has already been done.
  ///
  /// Concurrent calls share one request.
  Future<void> fetchMeetings() async {
    if (_isLoaded) return;
    await _refetch();
  }

  Future<void> _refetch() {
    return _fetching ??= _doFetch().whenComplete(() => _fetching = null);
  }

  Future<void> _doFetch() async {
    List<Meeting> meetings;
    do {
      _isFetchOutdated = false;
      meetings = (await api.getMeetings(connection)).meetings;
      if (_disposed) return;
    } while (_isFetchOutdated);
    _meetings
      ..clear()
      ..addEntries(meetings.map((meeting) => MapEntry(meeting.id, meeting)));
    _isLoaded = true;
    notifyListeners();
  }

  void handleMeetingEvent(MeetingEvent event) {
    _isFetchOutdated = true;
    switch (event) {
      case MeetingUpdateEvent(:final meeting):
        _meetings[meeting.id] = meeting;
      case MeetingRemoveEvent(:final meetingId):
        _meetings.remove(meetingId);
    }
    notifyListeners();
  }

  /// Update for the self-user joining or leaving a channel,
  /// which changes what meetings they can see.
  void handleSubscriptionsChanged() {
    _isFetchOutdated = true;
    if (!_isLoaded || _fetching != null) return;
    // On failure, the meetings of that channel are missing or stale
    // until the next time the data is fetched.
    unawaited(_refetch().catchError((Object _) {}));
  }

  bool isOrganizer(Meeting meeting) => meeting.organizerId == selfUserId;

  MeetingResponse selfResponse(Meeting meeting) {
    if (isOrganizer(meeting)) return MeetingResponse.accepted;
    return meeting.invitees
      .firstWhereOrNull((invitee) => invitee.userId == selfUserId)?.response
        ?? MeetingResponse.pending;
  }

  bool needsResponse(Meeting meeting, int now) =>
    !meeting.isPast(now) && selfResponse(meeting) == MeetingResponse.pending;

  /// The meetings grouped for display, without empty sections.
  Map<MeetingSection, List<Meeting>> sections(int now) {
    final today = _localDay(now);
    final result = {
      for (final section in MeetingSection.values) section: <Meeting>[],
    };
    final sorted = _meetings.values.sorted((a, b) {
      final byTime = a.startTime.compareTo(b.startTime);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    for (final meeting in sorted) {
      final section = meeting.isPast(now) ? MeetingSection.past
        : meeting.isOpen(now) ? MeetingSection.live
        : _localDay(meeting.startTime) == today ? MeetingSection.today
        : MeetingSection.upcoming;
      result[section]!.add(meeting);
    }
    result[MeetingSection.past] = result[MeetingSection.past]!.reversed.toList();
    return result..removeWhere((_, meetings) => meetings.isEmpty);
  }

  static DateTime _localDay(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    return DateTime(date.year, date.month, date.day);
  }
}
