import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../api/exception.dart';
import '../api/model/meeting.dart';
import '../api/model/model.dart';
import '../api/route/meetings.dart' as api;
import '../generated/l10n/zulip_localizations.dart';
import '../model/binding.dart';
import '../model/meeting.dart';
import '../model/store.dart';
import 'actions.dart';
import 'app_bar.dart';
import 'dialog.dart';
import 'icons.dart';
import 'message_list.dart';
import 'page.dart';
import 'store.dart';
import 'theme.dart';
import 'user.dart';

const _brandColor = Color(0xff007c70);

const _meetingDurations = [15, 30, 45, 60, 90, 120, 180];

Color _accentColor(BuildContext context) =>
  Theme.of(context).brightness == Brightness.dark
    ? const Color(0xff89efd8) : _brandColor;

ButtonStyle _primaryButtonStyle() => FilledButton.styleFrom(
  backgroundColor: _brandColor, foregroundColor: Colors.white);

extension _MeetingLabels on ZulipLocalizations {
  String meetingRepeat(MeetingRepeat repeat) => switch (repeat) {
    MeetingRepeat.never => meetingRepeatNever,
    MeetingRepeat.daily => meetingRepeatDaily,
    MeetingRepeat.weekdays => meetingRepeatWeekdays,
    MeetingRepeat.weekly => meetingRepeatWeekly,
    MeetingRepeat.monthly => meetingRepeatMonthly,
  };

  String meetingResponse(MeetingResponse response) => switch (response) {
    MeetingResponse.accepted => meetingResponseAccepted,
    MeetingResponse.maybe => meetingResponseMaybe,
    MeetingResponse.declined => meetingResponseDeclined,
    MeetingResponse.pending => meetingResponsePending,
  };

  String meetingDuration(int minutes) {
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return meetingDurationMinutes(rest);
    if (rest == 0) return meetingDurationHours(hours);
    return meetingDurationHoursAndMinutes(hours, rest);
  }
}

String _formatTime(BuildContext context, int timestamp) {
  return MessageTimestampStyle.timeOnly.format(timestamp,
    now: ZulipBinding.instance.utcNow().toLocal(),
    zulipLocalizations: ZulipLocalizations.of(context),
    twentyFourHourTimeMode: PerAccountStoreWidget.of(context)
      .userSettings.twentyFourHourTime)!;
}

String _formatDay(BuildContext context, DateTime date) {
  final zulipLocalizations = ZulipLocalizations.of(context);
  final now = ZulipBinding.instance.utcNow().toLocal();
  // Days are compared in UTC because a local day can be 23 or 25 hours long.
  final daysLeft = DateTime.utc(date.year, date.month, date.day)
    .difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  return switch (daysLeft) {
    0 => zulipLocalizations.today,
    1 => zulipLocalizations.meetingTomorrow,
    -1 => zulipLocalizations.yesterday,
    _ => DateFormat('EEE, MMM d, y').format(date),
  };
}

String _formatMeetingTime(BuildContext context, Meeting meeting) {
  final start = DateTime.fromMillisecondsSinceEpoch(meeting.startTime * 1000);
  return ZulipLocalizations.of(context).meetingTime(
    _formatDay(context, start),
    _formatTime(context, meeting.startTime),
    _formatTime(context, meeting.endTime));
}

String? _groupName(BuildContext context, int? channelId) {
  if (channelId == null) return null;
  return PerAccountStoreWidget.of(context).streams[channelId]?.name
    ?? ZulipLocalizations.of(context).meetingUnknownGroup;
}

String? _statusLabel(ZulipLocalizations zulipLocalizations, Meeting meeting, int now) {
  if (meeting.status == MeetingStatus.canceled) return zulipLocalizations.meetingStatusCanceled;
  if (meeting.isOver(now)) return zulipLocalizations.meetingStatusEnded;
  if (now >= meeting.endTime) return null;
  if (now >= meeting.startTime) return zulipLocalizations.meetingStatusLive;
  if (now >= meeting.opensAt) return zulipLocalizations.meetingStatusSoon;
  return null;
}

/// Do a request, and on failure show an error dialog with the given title.
///
/// Returns null on failure.
Future<T?> _tryRequest<T>(BuildContext context, {
  required String errorTitle,
  required Future<T> Function(PerAccountStore store) request,
}) async {
  try {
    return await request(PerAccountStoreWidget.of(context));
  } catch (e) {
    if (!context.mounted) return null;
    showErrorDialog(context: context,
      title: errorTitle,
      message: switch (e) {
        ZulipApiException() => e.message,
        _ => ZulipLocalizations.of(context).meetingErrorTryAgain,
      });
    return null;
  }
}

Future<void> _joinMeeting(BuildContext context, Meeting meeting) async {
  final result = await _tryRequest(context,
    errorTitle: ZulipLocalizations.of(context).meetingErrorJoinTitle,
    request: (store) => api.joinMeeting(store.connection, meetingId: meeting.id));
  if (result == null || !context.mounted) return;
  await PlatformActions.launchUrl(context, Uri.parse(result.url));
}

/// Calls setState regularly, to update what depends on the current time.
mixin _MeetingClockMixin<T extends StatefulWidget> on State<T> {
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }
}

/// Builds a button that is disabled while its action is in progress.
class _WithProgress extends StatefulWidget {
  const _WithProgress({required this.action, required this.builder});

  final Future<void> Function() action;
  final Widget Function(BuildContext context, VoidCallback? onPressed) builder;

  @override
  State<_WithProgress> createState() => _WithProgressState();
}

class _WithProgressState extends State<_WithProgress> {
  bool _inProgress = false;

  void _handlePress() async {
    setState(() => _inProgress = true);
    try {
      await widget.action();
    } finally {
      if (mounted) setState(() => _inProgress = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
    widget.builder(context, _inProgress ? null : _handlePress);
}

class _JoinButton extends StatelessWidget {
  const _JoinButton({required this.meeting});

  final Meeting meeting;

  @override
  Widget build(BuildContext context) {
    return _WithProgress(
      action: () => _joinMeeting(context, meeting),
      builder: (context, onPressed) => FilledButton(
        style: _primaryButtonStyle(),
        onPressed: onPressed,
        child: Text(ZulipLocalizations.of(context).meetingJoinButton)));
  }
}

class _ResponseButtons extends StatelessWidget {
  const _ResponseButtons({required this.meeting});

  final Meeting meeting;

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final selfResponse = PerAccountStoreWidget.of(context).meetings.selfResponse(meeting);

    Widget button(MeetingResponse response, String label) {
      final selected = response == selfResponse;
      return _WithProgress(
        action: () => _tryRequest(context,
          errorTitle: zulipLocalizations.meetingErrorResponseTitle,
          request: (store) => api.respondToMeeting(store.connection,
            meetingId: meeting.id, response: response)),
        builder: (context, onPressed) => ChoiceChip(
          label: Text(label),
          showCheckmark: false,
          selectedColor: _brandColor,
          labelStyle: selected ? const TextStyle(color: Colors.white) : null,
          selected: selected,
          onSelected: onPressed == null ? null : (_) {
            if (!selected) onPressed();
          }));
    }

    return Wrap(spacing: 8, children: [
      button(MeetingResponse.accepted, zulipLocalizations.meetingAcceptButton),
      button(MeetingResponse.maybe, zulipLocalizations.meetingMaybeButton),
      button(MeetingResponse.declined, zulipLocalizations.meetingDeclineButton),
    ]);
  }
}

class _MeetingIcon extends StatelessWidget {
  const _MeetingIcon({required this.meeting});

  final Meeting meeting;

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    return CircleAvatar(
      backgroundColor: _brandColor,
      child: Icon(meeting.isVideo ? Icons.videocam : Icons.call,
        semanticLabel: meeting.isVideo
          ? zulipLocalizations.meetingTypeVideo : zulipLocalizations.meetingTypeVoice,
        color: Colors.white));
  }
}

/// The title, time and status of a meeting.
class _MeetingSummary extends StatelessWidget {
  const _MeetingSummary({required this.meeting, required this.now, this.detail, this.trailing});

  final Meeting meeting;
  final int now;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final designVariables = DesignVariables.of(context);
    final status = _statusLabel(zulipLocalizations, meeting, now);
    final detailStyle = TextStyle(fontSize: 14, color: designVariables.labelMenuButton);

    return Row(spacing: 12, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _MeetingIcon(meeting: meeting),
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(meeting.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600,
              color: designVariables.title,
              decoration: meeting.status == MeetingStatus.canceled
                ? TextDecoration.lineThrough : null)),
          Text(_formatMeetingTime(context, meeting), style: detailStyle),
          if (meeting.repeat != MeetingRepeat.never)
            Text(zulipLocalizations.meetingRepeat(meeting.repeat), style: detailStyle),
          if (detail != null)
            Text(detail!, style: detailStyle,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          if (status != null)
            Text(status, style: detailStyle.copyWith(
              fontWeight: FontWeight.w600,
              color: meeting.isOpen(now) ? _accentColor(context) : null)),
        ])),
      ?trailing,
    ]);
  }
}

/// The "Meetings" page body.
///
/// See also:
///  * [HomePage], which shows this as one of its tabs.
class MeetingsPageBody extends StatefulWidget {
  const MeetingsPageBody({super.key, required this.isShown});

  /// Whether this tab is the current one.
  ///
  /// The meetings are fetched when that first happens.
  final bool isShown;

  @override
  State<MeetingsPageBody> createState() => _MeetingsPageBodyState();
}

class _MeetingsPageBodyState extends State<MeetingsPageBody>
    with PerAccountStoreAwareStateMixin<MeetingsPageBody>, _MeetingClockMixin {
  bool _fetchFailed = false;

  @override
  void onNewStore() {
    _fetchIfShown();
  }

  @override
  void didUpdateWidget(MeetingsPageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isShown && !oldWidget.isShown) _fetchIfShown();
  }

  void _fetchIfShown() async {
    if (!widget.isShown) return;
    final meetings = PerAccountStoreWidget.of(context).meetings;
    _fetchFailed = false;
    try {
      await meetings.fetchMeetings();
    } catch (_) {
      if (!mounted || meetings != PerAccountStoreWidget.of(context).meetings) return;
      setState(() => _fetchFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final meetings = PerAccountStoreWidget.of(context).meetings;

    return SafeArea(
      // The bottom inset is handled by the bottom navigation bar.
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(spacing: 8, children: [
            Expanded(child: FilledButton.icon(
              style: _primaryButtonStyle(),
              onPressed: () => Navigator.push(context,
                MeetingFormPage.buildRoute(context: context, startNow: true)),
              icon: const Icon(Icons.videocam),
              label: Text(zulipLocalizations.meetingMeetNowButton))),
            Expanded(child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: _accentColor(context)),
              onPressed: () => Navigator.push(context,
                MeetingFormPage.buildRoute(context: context, startNow: false)),
              icon: const Icon(Icons.event),
              label: Text(zulipLocalizations.meetingScheduleButton))),
          ])),
        Expanded(child: ListenableBuilder(
          listenable: meetings,
          builder: (context, _) {
            if (!meetings.isLoaded) {
              // Avoid animating a progress indicator where nobody sees it.
              if (!widget.isShown) return const SizedBox.shrink();
              return _fetchFailed ? _buildError(context) : const LoadingPlaceholder();
            }
            return _buildList(context, meetings);
          })),
      ]));
  }

  Widget _buildError(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    return Center(child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(zulipLocalizations.meetingErrorLoad),
        TextButton(
          onPressed: () {
            setState(() => _fetchFailed = false);
            _fetchIfShown();
          },
          child: Text(zulipLocalizations.meetingRetryButton)),
      ]));
  }

  Widget _buildList(BuildContext context, Meetings meetings) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final now = Meetings.currentTime();
    final sections = meetings.sections(now);
    if (sections.isEmpty) {
      return PageBodyEmptyContentPlaceholder(
        header: zulipLocalizations.meetingsEmptyPlaceholderHeader,
        message: zulipLocalizations.meetingsEmptyPlaceholderMessage);
    }

    final items = <Widget>[
      for (final MapEntry(key: section, value: sectionMeetings) in sections.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(header: true, child: Text(
            switch (section) {
              MeetingSection.live => zulipLocalizations.meetingSectionLive,
              MeetingSection.today => zulipLocalizations.today,
              MeetingSection.upcoming => zulipLocalizations.meetingSectionUpcoming,
              MeetingSection.past => zulipLocalizations.meetingSectionPast,
            },
            style: TextStyle(fontWeight: FontWeight.w600,
              color: DesignVariables.of(context).labelMenuButton)))),
        for (final meeting in sectionMeetings)
          MeetingItem(key: ValueKey(meeting.id), meeting: meeting, now: now),
      ],
    ];
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) => items[index]);
  }
}

/// A meeting in the list on [MeetingsPageBody].
@visibleForTesting
class MeetingItem extends StatelessWidget {
  const MeetingItem({super.key, required this.meeting, required this.now});

  final Meeting meeting;
  final int now;

  String _invitedLabel(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final store = PerAccountStoreWidget.of(context);
    final names = [
      ?_groupName(context, meeting.channelId),
      if (!store.meetings.isOrganizer(meeting))
        store.userDisplayName(meeting.organizerId),
      for (final invitee in meeting.invitees)
        if (invitee.invitedDirectly && invitee.userId != store.selfUserId)
          store.userDisplayName(invitee.userId),
    ];
    final shown = names.take(2).join(', ');
    return names.length <= 2 ? shown
      : zulipLocalizations.meetingInvitedAndOthers(shown, names.length - 2);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final meetings = PerAccountStoreWidget.of(context).meetings;
    return InkWell(
      onTap: () => Navigator.push(context,
        MeetingDetailsPage.buildRoute(context: context, meetingId: meeting.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: _MeetingSummary(meeting: meeting, now: now,
          detail: _invitedLabel(context),
          trailing: meeting.isOpen(now) ? _JoinButton(meeting: meeting)
            : meetings.needsResponse(meeting, now)
              ? Text(zulipLocalizations.meetingNewLabel,
                  style: TextStyle(fontWeight: FontWeight.w600, color: _accentColor(context)))
              : null)));
  }
}

/// A card for the meeting that a message is about.
///
/// If the meeting is not known, for example because the self-user is not
/// invited to it or the server is not reachable, this shows [fallback].
class MeetingCard extends StatefulWidget {
  const MeetingCard({super.key, required this.meetingId, required this.fallback});

  final int meetingId;
  final Widget fallback;

  @override
  State<MeetingCard> createState() => _MeetingCardState();
}

class _MeetingCardState extends State<MeetingCard>
    with PerAccountStoreAwareStateMixin<MeetingCard>, _MeetingClockMixin {
  @override
  void onNewStore() {
    unawaited(PerAccountStoreWidget.of(context).meetings.fetchMeetings()
      .catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final meetings = PerAccountStoreWidget.of(context).meetings;
    return ListenableBuilder(
      listenable: meetings,
      builder: (context, _) {
        final meeting = meetings.getMeeting(widget.meetingId);
        if (meeting == null) return widget.fallback;
        return _buildCard(context, meetings, meeting);
      });
  }

  Widget _buildCard(BuildContext context, Meetings meetings, Meeting meeting) {
    final now = Meetings.currentTime();
    final canRespond = !meeting.isOver(now) && !meetings.isOrganizer(meeting);
    final canJoin = meeting.isOpen(now);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Material(
          color: DesignVariables.of(context).mainBackground,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: DesignVariables.of(context).borderBar),
            borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.push(context,
              MeetingDetailsPage.buildRoute(context: context, meetingId: meeting.id)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  _MeetingSummary(meeting: meeting, now: now,
                    detail: _goingLabel(context, meeting)),
                  if (canRespond) _ResponseButtons(meeting: meeting),
                  if (canJoin) _JoinButton(meeting: meeting),
                ]))))));
  }
}

String _goingLabel(BuildContext context, Meeting meeting) {
  // The organizer is also going.
  final count = 1 + meeting.invitees
    .where((invitee) => invitee.response == MeetingResponse.accepted).length;
  return ZulipLocalizations.of(context).meetingGoingCount(count);
}

/// A page with all the details of a meeting, and what one can do with it.
class MeetingDetailsPage extends StatefulWidget {
  const MeetingDetailsPage({super.key, required this.meetingId});

  final int meetingId;

  static AccountRoute<void> buildRoute({int? accountId, BuildContext? context,
      required int meetingId}) {
    return MaterialAccountWidgetRoute(accountId: accountId, context: context,
      page: MeetingDetailsPage(meetingId: meetingId));
  }

  @override
  State<MeetingDetailsPage> createState() => _MeetingDetailsPageState();
}

class _MeetingDetailsPageState extends State<MeetingDetailsPage>
    with PerAccountStoreAwareStateMixin<MeetingDetailsPage>, _MeetingClockMixin {
  bool _fetchFailed = false;

  @override
  void onNewStore() {
    _fetch();
  }

  void _fetch() async {
    final meetings = PerAccountStoreWidget.of(context).meetings;
    _fetchFailed = false;
    try {
      await meetings.fetchMeetings();
    } catch (_) {
      if (!mounted || meetings != PerAccountStoreWidget.of(context).meetings) return;
      setState(() => _fetchFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final meetings = PerAccountStoreWidget.of(context).meetings;
    return Scaffold(
      appBar: ZulipAppBar(title: Text(zulipLocalizations.meetingPageTitle)),
      body: ListenableBuilder(
        listenable: meetings,
        builder: (context, _) {
          final meeting = meetings.getMeeting(widget.meetingId);
          if (meeting != null) return _buildDetails(context, meetings, meeting);
          if (meetings.isLoaded) {
            return PageBodyEmptyContentPlaceholder(
              header: zulipLocalizations.meetingNotFound);
          }
          if (_fetchFailed) {
            return PageBodyEmptyContentPlaceholder(
              header: zulipLocalizations.meetingErrorLoad);
          }
          return const LoadingPlaceholder();
        }));
  }

  Widget _buildDetails(BuildContext context, Meetings meetings, Meeting meeting) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final store = PerAccountStoreWidget.of(context);
    final now = Meetings.currentTime();
    final isOver = meeting.isOver(now);
    final canJoin = meeting.isOpen(now);
    final canChange = !isOver && (meetings.isOrganizer(meeting)
      || store.selfUser.role.isAtLeast(UserRole.administrator));
    final repeats = meeting.repeat != MeetingRepeat.never;
    final groupName = _groupName(context, meeting.channelId);
    final invitees = meeting.invitees.sorted((a, b) {
      final byResponse = a.response.index.compareTo(b.response.index);
      return byResponse != 0 ? byResponse
        : store.userDisplayName(a.userId).compareTo(store.userDisplayName(b.userId));
    });

    return ListView(
      padding: EdgeInsets.only(top: 16, bottom: 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              _MeetingSummary(meeting: meeting, now: now),
              if (!isOver && !meetings.isOrganizer(meeting))
                _ResponseButtons(meeting: meeting),
              if (canJoin)
                _JoinButton(meeting: meeting)
              else if (!isOver)
                Text(zulipLocalizations.meetingJoinHint(_formatTime(context, meeting.opensAt))),
              if (meeting.description.isNotEmpty) SelectableText(meeting.description),
              Semantics(header: true, child: Text(_goingLabel(context, meeting),
                style: const TextStyle(fontWeight: FontWeight.w600))),
              if (groupName != null) Text(zulipLocalizations.meetingGroupHint(groupName)),
            ])),
        _AttendeeItem(userId: meeting.organizerId,
          label: zulipLocalizations.meetingOrganizerLabel),
        for (final invitee in invitees)
          _AttendeeItem(userId: invitee.userId,
            label: zulipLocalizations.meetingResponse(invitee.response)),
        const Divider(),
        _ActionTile(icon: Icons.link,
          label: zulipLocalizations.meetingCopyLinkButton,
          onTap: () => PlatformActions.copyWithPopup(context: context,
            successContent: Text(zulipLocalizations.meetingLinkCopied),
            data: ClipboardData(
              text: store.realmUrl.resolve('#meetings/${meeting.id}').toString()))),
        if (canChange) ...[
          _ActionTile(icon: Icons.edit,
            label: zulipLocalizations.meetingEditButton,
            onTap: () => Navigator.push(context,
              MeetingFormPage.buildRoute(context: context, meeting: meeting))),
          if (canJoin)
            _ActionTile(icon: Icons.check,
              label: zulipLocalizations.meetingEndButton,
              onTap: () => _confirm(context,
                title: zulipLocalizations.meetingEndConfirmTitle,
                message: zulipLocalizations.meetingEndConfirmMessage,
                buttonLabel: zulipLocalizations.meetingEndButton,
                request: (store) => api.endMeeting(store.connection, meetingId: meeting.id))),
          if (repeats)
            _ActionTile(icon: Icons.event_busy,
              label: zulipLocalizations.meetingSkipButton,
              isDestructive: true,
              onTap: () => _confirm(context,
                title: zulipLocalizations.meetingSkipConfirmTitle,
                message: zulipLocalizations.meetingSkipConfirmMessage(
                  _formatMeetingTime(context, meeting)),
                buttonLabel: zulipLocalizations.meetingSkipButton,
                request: (store) => api.cancelMeeting(store.connection,
                  meetingId: meeting.id, onlyNext: true))),
          _ActionTile(icon: Icons.delete,
            label: repeats ? zulipLocalizations.meetingCancelAllButton
              : zulipLocalizations.meetingCancelButton,
            isDestructive: true,
            onTap: () => _confirm(context,
              title: zulipLocalizations.meetingCancelConfirmTitle,
              message: repeats ? zulipLocalizations.meetingCancelAllConfirmMessage
                : zulipLocalizations.meetingCancelConfirmMessage,
              buttonLabel: repeats ? zulipLocalizations.meetingCancelAllButton
                : zulipLocalizations.meetingCancelButton,
              request: (store) => api.cancelMeeting(store.connection,
                meetingId: meeting.id, onlyNext: false))),
        ],
      ]);
  }

  void _confirm(BuildContext context, {
    required String title,
    required String message,
    required String buttonLabel,
    required Future<void> Function(PerAccountStore store) request,
  }) async {
    final confirmed = await showSuggestedActionDialog(context: context,
      title: title,
      message: message,
      destructiveActionButton: true,
      actionButtonText: buttonLabel).result;
    if (confirmed != true || !context.mounted) return;
    await _tryRequest(context,
      errorTitle: ZulipLocalizations.of(context).meetingErrorChangeTitle,
      request: request);
  }
}

class _AttendeeItem extends StatelessWidget {
  const _AttendeeItem({required this.userId, required this.label});

  final int userId;
  final String label;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return ListTile(
      leading: Avatar(userId: userId, size: 36, borderRadius: 18),
      title: Text(userId == store.selfUserId
        ? ZulipLocalizations.of(context).meetingYou : store.userDisplayName(userId)),
      trailing: Text(label));
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? Theme.of(context).colorScheme.error : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: onTap);
  }
}

/// A form to create a meeting or change an existing one.
class MeetingFormPage extends StatefulWidget {
  const MeetingFormPage({super.key, required this.meeting, required this.startNow});

  /// The meeting to change, or null to create one.
  final Meeting? meeting;

  /// Whether a new meeting starts right away.
  final bool startNow;

  static AccountRoute<void> buildRoute({int? accountId, BuildContext? context,
      Meeting? meeting, bool startNow = false}) {
    assert(meeting == null || !startNow);
    return MaterialAccountWidgetRoute(accountId: accountId, context: context,
      page: MeetingFormPage(meeting: meeting, startNow: startNow));
  }

  @override
  State<MeetingFormPage> createState() => _MeetingFormPageState();
}

class _MeetingFormPageState extends State<MeetingFormPage>
    with PerAccountStoreAwareStateMixin<MeetingFormPage> {
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();
  bool _initialized = false;

  late final DateTime _originalStart;
  late DateTime _start;
  int _durationMinutes = 30;
  MeetingRepeat _repeat = MeetingRepeat.never;
  bool _isVideo = true;
  int? _channelId;
  Set<int> _inviteeIds = {};

  bool get _isNew => widget.meeting == null;

  @override
  void onNewStore() {
    // Keep what the user has entered when the store is replaced.
    if (_initialized) return;
    _initialized = true;

    final meeting = widget.meeting;
    if (meeting != null) {
      _titleController.text = meeting.title;
      _notesController.text = meeting.description;
      _start = DateTime.fromMillisecondsSinceEpoch(meeting.startTime * 1000);
      _durationMinutes = meeting.durationMinutes;
      _repeat = meeting.repeat;
      _isVideo = meeting.isVideo;
      _channelId = meeting.channelId;
      _inviteeIds = {
        for (final invitee in meeting.invitees)
          if (invitee.invitedDirectly) invitee.userId,
      };
    } else {
      final store = PerAccountStoreWidget.of(context);
      _titleController.text = ZulipLocalizations.of(context)
        .meetingDefaultTitle(store.selfUser.fullName);
      final now = ZulipBinding.instance.utcNow().toLocal();
      // The next half hour that is at least a few minutes away.
      _start = DateTime(now.year, now.month, now.day, now.hour,
        now.minute < 25 ? 30 : now.minute < 55 ? 60 : 90);
    }
    _originalStart = _start;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _pickDate() async {
    final now = ZulipBinding.instance.utcNow().toLocal();
    final date = await showDatePicker(context: context,
      initialDate: _start,
      firstDate: _start.isBefore(now) ? _start : now,
      lastDate: DateTime(now.year + 5, now.month, now.day));
    if (date == null || !mounted) return;
    setState(() => _start = _start.copyWith(
      year: date.year, month: date.month, day: date.day));
  }

  void _pickTime() async {
    final timeMode = PerAccountStoreWidget.of(context).userSettings.twentyFourHourTime;
    final time = await showTimePicker(context: context,
      initialTime: TimeOfDay.fromDateTime(_start),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          alwaysUse24HourFormat: switch (timeMode) {
            TwentyFourHourTimeMode.twelveHour => false,
            TwentyFourHourTimeMode.twentyFourHour => true,
            TwentyFourHourTimeMode.localeDefault =>
              MediaQuery.alwaysUse24HourFormatOf(context),
          }),
        child: child!));
    if (time == null || !mounted) return;
    setState(() => _start = _start.copyWith(hour: time.hour, minute: time.minute));
  }

  void _pickPeople() async {
    final result = await Navigator.push(context,
      _InviteePickerPage.buildRoute(context: context,
        selected: _inviteeIds,
        excludedUserId: widget.meeting?.organizerId
          ?? PerAccountStoreWidget.of(context).selfUserId));
    if (result == null || !mounted) return;
    setState(() => _inviteeIds = result);
  }

  Future<void> _submit() async {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      showErrorDialog(context: context,
        title: zulipLocalizations.meetingErrorSaveTitle,
        message: zulipLocalizations.meetingErrorNoTitle);
      return;
    }
    if (_channelId == null && _inviteeIds.isEmpty) {
      showErrorDialog(context: context,
        title: zulipLocalizations.meetingErrorSaveTitle,
        message: zulipLocalizations.meetingErrorNobodyInvited);
      return;
    }

    final timezone = await ZulipBinding.instance.getLocalTimezone();
    if (!mounted) return;
    final meeting = widget.meeting;
    final startTime = _start.millisecondsSinceEpoch ~/ 1000;
    final result = await _tryRequest(context,
      errorTitle: zulipLocalizations.meetingErrorSaveTitle,
      request: (store) {
        final fallbackTimezone = store.selfUser.timezone;
        final effectiveTimezone = timezone
          ?? (fallbackTimezone.isEmpty ? 'UTC' : fallbackTimezone);
        if (meeting == null) {
          return api.createMeeting(store.connection,
            title: title,
            description: _notesController.text.trim(),
            isVideo: _isVideo,
            startTime: widget.startNow ? null : startTime,
            durationMinutes: _durationMinutes,
            repeat: widget.startNow ? MeetingRepeat.never : _repeat,
            timezone: effectiveTimezone,
            channelId: _channelId,
            inviteeIds: _inviteeIds.toList());
        }
        final isRescheduled = _start != _originalStart;
        return api.updateMeeting(store.connection,
          meetingId: meeting.id,
          title: title,
          description: _notesController.text.trim(),
          isVideo: _isVideo,
          startTime: isRescheduled ? startTime : null,
          durationMinutes: _durationMinutes,
          repeat: _repeat,
          timezone: isRescheduled ? effectiveTimezone : null,
          inviteeIds: _inviteeIds.toList());
      });
    if (result == null || !mounted) return;

    if (widget.startNow) await _joinMeeting(context, result.meeting);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final store = PerAccountStoreWidget.of(context);
    final groups = store.subscriptions.values
      .where((channel) => channel.isBroadcast != true && !channel.isArchived)
      .sorted((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final isGroupListed = _channelId == null
      || groups.any((channel) => channel.streamId == _channelId);

    final fields = [
      TextField(
        controller: _titleController,
        maxLength: 100,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: zulipLocalizations.meetingTitleLabel)),
      if (!widget.startNow) ...[
        _PickerField(
          label: zulipLocalizations.meetingDateLabel,
          value: _formatDay(context, _start),
          icon: Icons.event,
          onTap: _pickDate),
        _PickerField(
          label: zulipLocalizations.meetingStartTimeLabel,
          value: _formatTime(context, _start.millisecondsSinceEpoch ~/ 1000),
          icon: Icons.schedule,
          onTap: _pickTime),
      ],
      DropdownButtonFormField<int>(
        initialValue: _durationMinutes,
        isExpanded: true,
        decoration: InputDecoration(labelText: zulipLocalizations.meetingLengthLabel),
        items: [
          for (final minutes in {..._meetingDurations, _durationMinutes}.sorted((a, b) => a - b))
            DropdownMenuItem(value: minutes,
              child: Text(zulipLocalizations.meetingDuration(minutes))),
        ],
        onChanged: (value) => setState(() => _durationMinutes = value!)),
      if (!widget.startNow)
        DropdownButtonFormField<MeetingRepeat>(
          initialValue: _repeat,
          isExpanded: true,
          decoration: InputDecoration(labelText: zulipLocalizations.meetingRepeatLabel),
          items: [
            for (final repeat in MeetingRepeat.values)
              DropdownMenuItem(value: repeat,
                child: Text(zulipLocalizations.meetingRepeat(repeat))),
          ],
          onChanged: (value) => setState(() => _repeat = value!)),
      DropdownButtonFormField<bool>(
        initialValue: _isVideo,
        isExpanded: true,
        decoration: InputDecoration(labelText: zulipLocalizations.meetingTypeLabel),
        items: [
          DropdownMenuItem(value: true, child: Text(zulipLocalizations.meetingTypeVideo)),
          DropdownMenuItem(value: false, child: Text(zulipLocalizations.meetingTypeVoice)),
        ],
        onChanged: (value) => setState(() => _isVideo = value!)),
      DropdownButtonFormField<int?>(
        initialValue: _channelId,
        isExpanded: true,
        decoration: InputDecoration(labelText: zulipLocalizations.meetingGroupLabel),
        items: [
          DropdownMenuItem(value: null, child: Text(zulipLocalizations.meetingNoGroup)),
          for (final channel in groups)
            DropdownMenuItem(value: channel.streamId,
              child: Text(channel.name, overflow: TextOverflow.ellipsis)),
          if (!isGroupListed)
            DropdownMenuItem(value: _channelId,
              child: Text(_groupName(context, _channelId)!, overflow: TextOverflow.ellipsis)),
        ],
        // The server does not support moving a meeting to another group.
        onChanged: _isNew ? (value) => setState(() => _channelId = value) : null),
      _PickerField(
        label: zulipLocalizations.meetingPeopleLabel,
        value: _inviteeIds.isEmpty ? zulipLocalizations.meetingNobodyChosen
          : _inviteeIds.map(store.userDisplayName).join(', '),
        icon: ZulipIcons.two_person,
        onTap: _pickPeople),
      TextField(
        controller: _notesController,
        maxLength: 2000,
        minLines: 2,
        maxLines: 6,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: zulipLocalizations.meetingNotesLabel)),
      _WithProgress(
        action: _submit,
        builder: (context, onPressed) => FilledButton(
          style: _primaryButtonStyle(),
          onPressed: onPressed,
          child: Text(!_isNew ? zulipLocalizations.meetingSaveButton
            : widget.startNow ? zulipLocalizations.meetingStartButton
            : zulipLocalizations.meetingScheduleSubmitButton))),
    ];

    return Scaffold(
      appBar: ZulipAppBar(title: Text(_isNew
        ? zulipLocalizations.meetingNewPageTitle : zulipLocalizations.meetingEditPageTitle)),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: fields)));
  }
}

/// A form field whose value is chosen on another page or in a dialog.
class _PickerField extends StatelessWidget {
  const _PickerField({
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, suffixIcon: Icon(icon)),
          child: Text(value, maxLines: 3, overflow: TextOverflow.ellipsis))));
  }
}

/// A page to choose people from everyone in the organization.
///
/// When done, this pops with the IDs of the chosen users.
class _InviteePickerPage extends StatefulWidget {
  const _InviteePickerPage({required this.selected, required this.excludedUserId});

  final Set<int> selected;
  final int excludedUserId;

  static AccountRoute<Set<int>> buildRoute({required BuildContext context,
      required Set<int> selected, required int excludedUserId}) {
    return MaterialAccountWidgetRoute(context: context,
      page: _InviteePickerPage(selected: selected, excludedUserId: excludedUserId));
  }

  @override
  State<_InviteePickerPage> createState() => _InviteePickerPageState();
}

class _InviteePickerPageState extends State<_InviteePickerPage> {
  late final Set<int> _selected = {...widget.selected};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final store = PerAccountStoreWidget.of(context);
    final users = store.allUsers
      .where((user) => user.isActive && !user.isBot
        && user.userId != widget.excludedUserId
        && user.fullName.toLowerCase().contains(_query))
      .sorted((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));

    return Scaffold(
      appBar: ZulipAppBar(
        title: Text(zulipLocalizations.meetingPeopleLabel),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _selected),
            child: Text(zulipLocalizations.meetingPeopleDoneButton(_selected.length))),
        ]),
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: zulipLocalizations.meetingPeopleSearchHint,
                prefixIcon: const Icon(ZulipIcons.search)))),
          Expanded(child: users.isEmpty
            ? PageBodyEmptyContentPlaceholder(header: zulipLocalizations.meetingPeopleNotFound)
            : ListView.builder(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                itemCount: users.length,
                itemBuilder: (context, index) {
                  final user = users[index];
                  return CheckboxListTile(
                    key: ValueKey(user.userId),
                    secondary: Avatar(userId: user.userId, size: 36, borderRadius: 18),
                    title: Text(store.userDisplayName(user.userId)),
                    value: _selected.contains(user.userId),
                    onChanged: (selected) => setState(() {
                      if (selected!) {
                        _selected.add(user.userId);
                      } else {
                        _selected.remove(user.userId);
                      }
                    }));
                })),
        ])));
  }
}
