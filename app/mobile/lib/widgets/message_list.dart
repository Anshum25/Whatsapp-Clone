import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/binding.dart';
import '../model/database.dart';
import '../model/message_list.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import '../model/unreads.dart';
import 'action_sheet.dart';
import 'actions.dart';
import 'app_bar.dart';
import 'button.dart';
import 'color.dart';
import 'compose_box.dart';
import 'icons.dart';
import 'input.dart';
import 'page.dart';
import 'profile.dart';
import 'scrolling.dart';
import 'sticky_header.dart';
import 'nivasky_bubble.dart';
import 'nivasky_chat_header.dart';
import 'nivasky_ui.dart';
import 'store.dart';
import 'text.dart';
import 'theme.dart';
import 'user.dart';

/// Message-list styles that differ between light and dark themes.
class MessageListTheme extends ThemeExtension<MessageListTheme> {
  static final light = MessageListTheme._(
    dmRecipientHeaderBg: const HSLColor.fromAHSL(1, 46, 0.35, 0.93).toColor(),
    labelTime: const HSLColor.fromAHSL(0.49, 0, 0, 0).toColor(),
    senderBotIcon: const HSLColor.fromAHSL(1, 180, 0.08, 0.65).toColor(),
    streamRecipientHeaderChevronRight: Colors.black.withValues(alpha: 0.3),

    // From the Figma mockup at:
    //   https://www.figma.com/file/1JTNtYo9memgW7vV6d0ygq/Zulip-Mobile?node-id=132-9684
    // See discussion about design at:
    //   https://chat.zulip.org/#narrow/stream/243-mobile-team/topic/flutter.3A.20unread.20marker/near/1658008
    // (Web uses a left-to-right gradient from hsl(217deg 64% 59%) to transparent,
    // in both light and dark theme.)
    unreadMarker: const HSLColor.fromAHSL(1, 227, 0.78, 0.59).toColor(),

    unreadMarkerGap: Colors.white.withValues(alpha: 0.6),
  );

  static final dark = MessageListTheme._(
    dmRecipientHeaderBg: const HSLColor.fromAHSL(1, 46, 0.15, 0.2).toColor(),
    labelTime: const HSLColor.fromAHSL(0.5, 0, 0, 1).toColor(),
    senderBotIcon: const HSLColor.fromAHSL(1, 180, 0.05, 0.5).toColor(),
    streamRecipientHeaderChevronRight: Colors.white.withValues(alpha: 0.3),

    // 0.75 opacity from here:
    //   https://www.figma.com/design/1JTNtYo9memgW7vV6d0ygq/Zulip-Mobile?node-id=807-33998&m=dev
    // Discussion, some weeks after the discussion linked on the light variant:
    //   https://github.com/zulip/zulip-flutter/pull/317#issuecomment-1784311663
    // where Vlad includes screenshots that look like they're from there.
    unreadMarker: const HSLColor.fromAHSL(0.75, 227, 0.78, 0.59).toColor(),

    unreadMarkerGap: Colors.transparent,
  );

  MessageListTheme._({
    required this.dmRecipientHeaderBg,
    required this.labelTime,
    required this.senderBotIcon,
    required this.streamRecipientHeaderChevronRight,
    required this.unreadMarker,
    required this.unreadMarkerGap,
  });

  /// The [MessageListTheme] from the context's active theme.
  ///
  /// The [ThemeData] must include [MessageListTheme] in [ThemeData.extensions].
  static MessageListTheme of(BuildContext context) {
    final theme = Theme.of(context);
    final extension = theme.extension<MessageListTheme>();
    assert(extension != null);
    return extension!;
  }

  final Color dmRecipientHeaderBg;
  final Color labelTime;
  final Color senderBotIcon;
  final Color streamRecipientHeaderChevronRight;
  final Color unreadMarker;
  final Color unreadMarkerGap;

  @override
  MessageListTheme copyWith({
    Color? dmRecipientHeaderBg,
    Color? labelTime,
    Color? senderBotIcon,
    Color? streamRecipientHeaderChevronRight,
    Color? unreadMarker,
    Color? unreadMarkerGap,
  }) {
    return MessageListTheme._(
      dmRecipientHeaderBg: dmRecipientHeaderBg ?? this.dmRecipientHeaderBg,
      labelTime: labelTime ?? this.labelTime,
      senderBotIcon: senderBotIcon ?? this.senderBotIcon,
      streamRecipientHeaderChevronRight: streamRecipientHeaderChevronRight ?? this.streamRecipientHeaderChevronRight,
      unreadMarker: unreadMarker ?? this.unreadMarker,
      unreadMarkerGap: unreadMarkerGap ?? this.unreadMarkerGap,
    );
  }

  @override
  MessageListTheme lerp(MessageListTheme other, double t) {
    if (identical(this, other)) {
      return this;
    }
    return MessageListTheme._(
      dmRecipientHeaderBg: Color.lerp(dmRecipientHeaderBg, other.dmRecipientHeaderBg, t)!,
      labelTime: Color.lerp(labelTime, other.labelTime, t)!,
      senderBotIcon: Color.lerp(senderBotIcon, other.senderBotIcon, t)!,
      streamRecipientHeaderChevronRight: Color.lerp(streamRecipientHeaderChevronRight, other.streamRecipientHeaderChevronRight, t)!,
      unreadMarker: Color.lerp(unreadMarker, other.unreadMarker, t)!,
      unreadMarkerGap: Color.lerp(unreadMarkerGap, other.unreadMarkerGap, t)!,
    );
  }
}

/// The interface for the state of a [MessageListPage].
///
/// To obtain one of these, see [MessageListPage.ancestorOf].
abstract class MessageListPageState extends State<MessageListPage> {
  /// The narrow for this page's message list.
  Narrow get narrow;

  /// Resets the [MessageListView] model, triggering an initial fetch.
  ///
  /// If [anchor] isn't passed, reuses the anchor from the last initial fetch.
  ///
  /// Useful when updates won't arrive through the event system,
  /// as when showing an unsubscribed channel.
  /// (New-message events aren't sent for unsubscribed channels.)
  ///
  /// Does nothing if [MessageList] has not mounted yet.
  void refresh([Anchor? anchor]);

  /// The [ComposeBoxState] for this [MessageListPage]'s compose box,
  /// if this [MessageListPage] offers a compose box and it has mounted,
  /// else null.
  ComposeBoxState? get composeBoxState;

  /// The active [MessageListView].
  ///
  /// This is null if [MessageList] has not mounted yet.
  MessageListView? get model;

  /// This view's decision whether to mark read on scroll,
  /// overriding [GlobalSettings.markReadOnScroll].
  ///
  /// For example, this is set to false after pressing
  /// "Mark as unread from here" in the message action sheet.
  bool? get markReadOnScroll;
  set markReadOnScroll(bool? value);

  /// For a message from a muted sender, reveal the sender and content,
  /// replacing the "Muted user" placeholder.
  void revealMutedMessage(int messageId);

  /// For a message from a muted sender, hide the sender and content again
  /// with the "Muted user" placeholder.
  void unrevealMutedMessage(int messageId);
}

class MessageListPage extends StatefulWidget {
  const MessageListPage({
    super.key,
    required this.initNarrow,
    this.initAnchorMessageId,
  });

  /// The maximum width for the messages
  /// and for the content of the compose box and its banner.
  ///
  /// This helps with readability, eye strain, and user focus
  /// when the screen is very wide.
  // TODO(design) this can look a bit silly on very large tablets in landscape,
  //   where the app bar and compose box stretch to full width, leaving
  //   the messages and compose-box content in a centered ~half-width column:
  //     https://github.com/zulip/zulip-flutter/pull/2225#issuecomment-4174040384
  //   The right eventual solution might be to fit more UI on the screen,
  //   such as sidebars (like in web), subject to breakpoints.
  static const double maxContentWidth = 760;

  static AccountRoute<void> buildRoute({
    int? accountId,
    BuildContext? context,
    GlobalKey<MessageListPageState>? key,
    required Narrow narrow,
    int? initAnchorMessageId,
  }) {
    return MaterialAccountWidgetRoute(
      accountId: accountId,
      context: context,
      page: MessageListPage(
        key: key,
        initNarrow: narrow is TopicNarrow ? ChannelNarrow(narrow.channelId) : narrow,
        initAnchorMessageId: initAnchorMessageId));
  }

  /// The [MessageListPageState] for the page at the given route.
  ///
  /// The route must be a [WidgetRoute] for [MessageListPage].
  ///
  /// Null if the route is not mounted in the widget tree.
  static MessageListPageState? stateOfRoute(Route<void> route) {
    if (!(route is WidgetRoute && route.page is MessageListPage)) {
      assert(false, 'MessageListPage.stateOfRoute expects a MessageListPage route');
      return null;
    }
    final element = route.pageElement;
    if (element == null) return null;
    assert(element.widget == route.page);

    return (element as StatefulElement).state as MessageListPageState;
  }

  /// The current narrow, as updated, for the given [MessageListPage] route.
  ///
  /// The route must be a [WidgetRoute] for [MessageListPage].
  ///
  /// This uses [MessageListPageState.narrow] to take into account any updates
  /// that have happened since the route was navigated to.
  static Narrow currentNarrow(Route<void> route) {
    final state = stateOfRoute(route);
    if (state == null) {
      // The page is not yet mounted.  Either the route has not yet been
      // navigated to, or there hasn't yet been a new frame since it was.
      // Either way, there's been no change to its narrow.
      return ((route as WidgetRoute).page as MessageListPage).initNarrow;
    }
    // The page is mounted, and may have changed its narrow.
    return state.narrow;
  }

  /// The "revealed" state of a message from a muted sender,
  /// if there is a [MessageListPage] ancestor, else null.
  ///
  /// This is updated via [MessageListPageState.revealMutedMessage]
  /// and [MessageListPageState.unrevealMutedMessage].
  ///
  /// Uses the efficient [BuildContext.dependOnInheritedWidgetOfExactType],
  /// so this is safe to call in a build method.
  static RevealedMutedMessagesState? maybeRevealedMutedMessagesOf(BuildContext context) {
    final state =
      context.dependOnInheritedWidgetOfExactType<_RevealedMutedMessagesProvider>()
      ?.state;
    return state;
  }

  /// The [MessageListPageState] above this context in the tree.
  ///
  /// Uses the inefficient [BuildContext.findAncestorStateOfType];
  /// don't call this in a build method.
  ///
  /// See also:
  ///  * [maybeAncestorOf], which returns null instead of throwing
  ///    when an ancestor [MessageListPageState] is not found.
  static MessageListPageState ancestorOf(BuildContext context) {
    final state = maybeAncestorOf(context);
    assert(state != null, 'No MessageListPage ancestor');
    return state!;
  }

  /// The [MessageListPageState] above this context in the tree, if any.
  ///
  /// Uses the inefficient [BuildContext.findAncestorStateOfType];
  /// don't call this in a build method.
  ///
  /// See also:
  ///  * [ancestorOf], which throws instead of returning null
  ///    when an ancestor [MessageListPageState] is not found.
  // If we do find ourselves wanting this in a build method, it won't be hard
  // to enable that: we'd just need to add an [InheritedWidget] here.
  static MessageListPageState? maybeAncestorOf(BuildContext context) {
    return context.findAncestorStateOfType<_MessageListPageState>();
  }

  final Narrow initNarrow;
  final int? initAnchorMessageId; // TODO(#1564) highlight target upon load

  @override
  State<MessageListPage> createState() => _MessageListPageState();

  /// In debug mode, controls whether mark-read-on-scroll is enabled,
  /// overriding [GlobalSettings.markReadOnScroll]
  /// and [MessageListPageState.markReadOnScroll].
  ///
  /// Outside of debug mode, this is always true and the setter has no effect.
  static bool get debugEnableMarkReadOnScroll {
    bool result = true;
    assert(() {
      result = _debugEnableMarkReadOnScroll;
      return true;
    }());
    return result;
  }
  static bool _debugEnableMarkReadOnScroll = true;
  static set debugEnableMarkReadOnScroll(bool value) {
    assert(() {
      _debugEnableMarkReadOnScroll = value;
      return true;
    }());
  }

  @visibleForTesting
  static void debugReset() {
    _debugEnableMarkReadOnScroll = true;
  }
}

class _MessageListPageState extends State<MessageListPage> implements MessageListPageState {
  @override
  late Narrow narrow;

  @override
  void refresh([Anchor? anchor]) {
    // TODO If anchor isn't passed, check if there's some onscreen message
    //   we can anchor to, before defaulting to model.anchor.
    //   Update the dartdoc on this method with the new behavior.
    model?.renarrowAndFetch(narrow, anchor ?? model!.anchor);
  }

  @override
  ComposeBoxState? get composeBoxState => _composeBoxKey.currentState;
  final GlobalKey<ComposeBoxState> _composeBoxKey = GlobalKey();

  @override
  MessageListView? get model => _messageListKey.currentState?.model;
  final GlobalKey<_MessageListState> _messageListKey = GlobalKey();

  @override
  bool? get markReadOnScroll => _markReadOnScroll;
  bool? _markReadOnScroll;
  @override
  set markReadOnScroll(bool? value) {
    setState(() {
      _markReadOnScroll = value;
    });
  }

  final _revealedMutedMessages = RevealedMutedMessagesState();

  @override
  void revealMutedMessage(int messageId) {
    _revealedMutedMessages._add(messageId);
  }

  @override
  void unrevealMutedMessage(int messageId) {
    _revealedMutedMessages._remove(messageId);
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initNarrow;
    narrow = initial is TopicNarrow ? ChannelNarrow(initial.channelId) : initial;
  }

  void _narrowChanged(Narrow newNarrow) {
    setState(() {
      narrow = newNarrow;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Fetch the whole group, but keep the server-required destination internal.
    final chat = narrow;
    final destination = chat is ChannelNarrow
      ? TopicNarrow(chat.channelId,
          mainTopic(PerAccountStoreWidget.of(context), chat.channelId))
      : chat;
    final Anchor initAnchor;
    if (narrow is KeywordSearchNarrow) {
      initAnchor = AnchorCode.newest;
    } else if (widget.initAnchorMessageId != null) {
      initAnchor = NumericAnchor(widget.initAnchorMessageId!);
    } else {
      final globalSettings = GlobalStoreWidget.settingsOf(context);
      final useFirstUnread = globalSettings.shouldVisitFirstUnread(narrow: narrow);
      initAnchor = useFirstUnread ? AnchorCode.firstUnread : AnchorCode.newest;
    }

    Widget result = Scaffold(
      appBar: _MessageListAppBar.build(context, narrow: narrow, destination: destination),
      // TODO question for Vlad: for a stream view, should we set the Scaffold's
      //   [backgroundColor] based on stream color, as in this frame:
      //     https://www.figma.com/file/1JTNtYo9memgW7vV6d0ygq/Zulip-Mobile?node-id=132%3A9684&mode=dev
      //   That's not obviously preferred over the default background that
      //   we matched to the Figma in 21dbae120. See another frame, which uses that:
      //     https://www.figma.com/file/1JTNtYo9memgW7vV6d0ygq/Zulip-Mobile?node-id=147%3A9088&mode=dev
      body: Builder(
        builder: (BuildContext context) {
          return Column(
          // Children are expected to take the full horizontal space
          // and handle the horizontal device insets.
          // The bottom inset should be handled by the last child only.
          children: [
            MediaQuery.removePadding(
              // Scaffold knows about the app bar, and so has run this
              // BuildContext, which is under `body`, through
              // MediaQuery.removePadding with `removeTop: true`.
              context: context,

              // The compose box, when present, pads the bottom inset.
              // TODO(#311) If we have a bottom nav, it will pad the bottom
              //   inset, and this should always be true.
              removeBottom: ComposeBox.hasComposeBox(narrow),

              child: Expanded(
                child: ChatWallpaper(child: MessageList(
                  key: _messageListKey,
                  narrow: narrow,
                  initAnchor: initAnchor,
                  onNarrowChanged: _narrowChanged,
                  markReadOnScroll: markReadOnScroll,
                )))),
            if (ComposeBox.hasComposeBox(narrow))
              ComposeBox(key: _composeBoxKey, narrow: destination)
          ]);
        }));

    // Insert a PageRoot here (under MessageListPage),
    // to provide a context that can be used for MessageListPage.ancestorOf.
    result = PageRoot(child: result);

    result = _RevealedMutedMessagesProvider(state: _revealedMutedMessages,
      child: result);

    return result;
  }
}

// Conceptually this should be a widget class.  But it needs to be a
// PreferredSizeWidget, with the `preferredSize` that the underlying AppBar
// will have... and there's currently no good way to get that value short of
// constructing the whole AppBar widget with all its properties.
// So this has to be built eagerly by its parent's build method,
// making it a build function rather than a widget.  Discussion:
//   https://github.com/zulip/zulip-flutter/pull/1662#discussion_r2183471883
// Still we can organize it on a class, with the name the widget would have.
// TODO(upstream): AppBar should expose a bit more API so that it's possible
//   to customize by composition in a reasonable way.
abstract class _MessageListAppBar {
  static PreferredSizeWidget build(BuildContext context, {
    required Narrow narrow,
    required Narrow destination,
  }) {
    if (destination is SendableNarrow) {
      return ChatHeader(narrow: narrow, destination: destination);
    }
    final zulipLocalizations = ZulipLocalizations.of(context);
    return ZulipAppBar(
      centerTitle: false,
      title: switch (narrow) {
        MentionsNarrow() => Text(zulipLocalizations.mentionsPageTitle),
        StarredMessagesNarrow() => Text(zulipLocalizations.starredMessagesPageTitle),
        KeywordSearchNarrow() => Builder(builder: (context) => _SearchBar(
          onSubmitted: (narrow) => MessageListPage.ancestorOf(context)
            .model!.renarrowAndFetch(narrow, AnchorCode.newest))),
        _ => Text(zulipLocalizations.combinedFeedPageTitle),
      });
  }
}

class RevealedMutedMessagesState extends ChangeNotifier {
  final Set<int> _revealedMessages = {};

  bool isMutedMessageRevealed(int messageId) =>
    _revealedMessages.contains(messageId);

  void _add(int messageId) {
    _revealedMessages.add(messageId);
    notifyListeners();
  }

  void _remove(int messageId) {
    _revealedMessages.remove(messageId);
    notifyListeners();
  }
}

class _RevealedMutedMessagesProvider extends InheritedNotifier<RevealedMutedMessagesState> {
  const _RevealedMutedMessagesProvider({
    required RevealedMutedMessagesState state,
    required super.child,
  }) : super(notifier: state);

  RevealedMutedMessagesState get state => notifier!;
}

class _SearchBar extends StatefulWidget {
  const _SearchBar({required this.onSubmitted});

  final void Function(KeywordSearchNarrow) onSubmitted;

  @override
  State<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<_SearchBar> {
  late TextEditingController _controller;

  static KeywordSearchNarrow _valueToNarrow(String value) =>
    KeywordSearchNarrow(value.trim());

  @override
  void initState() {
    _controller = TextEditingController();
    super.initState();
  }

  void _handleSubmitted(String value) {
    widget.onSubmitted(_valueToNarrow(value));
  }

  void _clearInput() {
    _controller.clear();
    _handleSubmitted('');
  }

  @override
  Widget build(BuildContext context) {
    final designVariables = DesignVariables.of(context);
    final zulipLocalizations = ZulipLocalizations.of(context);

    return TextField(
      controller: _controller,
      autocorrect: false,

      // Servers as of 2025-07 seem to require straight quotes for the
      // "exact match"- style query. (N.B. the doc says this param is iOS-only.)
      smartQuotesType: SmartQuotesType.disabled,

      autofocus: true,
      onSubmitted: _handleSubmitted,
      style: filledInputTextStyle(designVariables),
      textInputAction: TextInputAction.search,
      decoration: baseFilledInputDecoration(designVariables)
        .copyWith(
          hintText: zulipLocalizations.searchMessagesHintText,
          prefixIcon: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 0, 8),
            child: Icon(size: 24, ZulipIcons.search)),
          prefixIconColor: designVariables.labelSearchPrompt,
          prefixIconConstraints: BoxConstraints(),
          suffixIconConstraints: BoxConstraints.tight(ZulipIconButtonSize.medium.surface),
          suffixIcon: ZulipIconButton(
            icon: ZulipIcons.remove,
            tooltip: zulipLocalizations.searchMessagesClearButtonTooltip,
            onPressed: _clearInput,
            size: .medium,
            backgroundWhenPressed: false,
            intent: .neutral)));
  }
}


/// The approximate height of a short message in the message list.
const _kShortMessageHeight = 80;

/// The point at which we fetch more history, in pixels from the start or end.
///
/// When the user scrolls to within this distance of the start (or end) of the
/// history we currently have, we make a request to fetch the next batch of
/// older (or newer) messages.
//
// When the user reaches this point, they're at least halfway through the
// previous batch.
const kFetchMessagesBufferPixels = (kMessageListFetchBatchSize / 2) * _kShortMessageHeight;

/// The message list.
///
/// Takes the full screen width, keeping its contents
/// out of the horizontal insets with transparent [SafeArea] padding.
/// When there is no [ComposeBox], also takes responsibility
/// for dealing with the bottom inset.
class MessageList extends StatefulWidget {
  const MessageList({
    super.key,
    required this.narrow,
    required this.initAnchor,
    required this.onNarrowChanged,
    required this.markReadOnScroll,
  });

  final Narrow narrow;
  final Anchor initAnchor;
  final void Function(Narrow newNarrow) onNarrowChanged;
  final bool? markReadOnScroll;

  @override
  State<StatefulWidget> createState() => _MessageListState();
}

class _MessageListState extends State<MessageList> with PerAccountStoreAwareStateMixin<MessageList> {
  final GlobalKey _scrollViewKey = GlobalKey();

  MessageListView get model => _model!;
  MessageListView? _model;

  final MessageListScrollController scrollController = MessageListScrollController();

  final ValueNotifier<bool> _scrollToBottomVisible = ValueNotifier<bool>(false);

  ReadTicks? _readTicks;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_scrollChanged);
  }

  @override
  void onNewStore() { // TODO(#464) try to keep using old model until new one gets messages
    final anchor = _model == null ? widget.initAnchor : _model!.anchor;
    _model?.dispose();
    _initModel(PerAccountStoreWidget.of(context), anchor);
  }

  @override
  void dispose() {
    _readTicks?.dispose();
    _model?.dispose();
    scrollController.dispose();
    _scrollToBottomVisible.dispose();
    super.dispose();
  }

  void _initModel(PerAccountStore store, Anchor anchor) {
    var narrow = widget.narrow;
    if (narrow is TopicNarrow) {
      // Normalize topic name.  See #1717.
      narrow = TopicNarrow(narrow.channelId,
        store.processTopicLikeServer(narrow.topic),
        with_: narrow.with_);
      if (narrow != widget.narrow) {
        SchedulerBinding.instance.scheduleFrameCallback((_) {
          widget.onNarrowChanged(narrow);
        });
      }
    }
    _readTicks?.dispose();
    _readTicks = ReadTicks(store, narrow);
    _model = MessageListView.init(store: store,
      narrow: narrow, anchor: anchor);
    model.addListener(_modelChanged);
    model.fetchInitial();
  }

  bool _autofocusDecided = false;
  int? _newestMessageId;

  void _modelChanged() {
    // When you're scrolling quickly, our mark-as-read requests include the
    // messages *between* _messagesRecentlyInViewport and the messages currently
    // in view, so that messages don't get left out because you were scrolling
    // so fast that they never rendered onscreen.
    //
    // Here, the onscreen messages might be totally different,
    // and not because of scrolling; e.g. because the narrow changed.
    // Avoid "filling in" a mark-as-read request with totally wrong messages,
    // by forgetting the old range.
    _messagesRecentlyInViewport = null;

    final newestMessageId = model.messages.lastOrNull?.id;
    if (model.fetched && newestMessageId != _newestMessageId) {
      // Whoever wrote a new message has probably read the ones before it.
      _newestMessageId = newestMessageId;
      _readTicks?.check();
    }

    if (model.narrow != widget.narrow) {
      // Either:
      // - A message move event occurred, where propagate mode is
      //   [PropagateMode.changeAll] or [PropagateMode.changeLater]. Or:
      // - We fetched a "with" / topic-permalink narrow, and the response
      //   redirected us to the new location of the operand message ID.
      widget.onNarrowChanged(model.narrow);
    }
    // TODO when model reset, reset scroll
    setState(() {
      // The actual state lives in the [MessageListView] model.
      // This method was called because that just changed.
    });

    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!model.fetched || !scrollController.hasClients) {
        return;
      }

      // If fetchInitial or fetchOlder/fetchNewer
      // haven't filled model.messages with any visible (i.e. unmuted) messages,
      // or anyway not enough to fill the screen, fetch again.
      // If we're in a long run of muted messages, this has the effect of
      // fetching in a loop until we've either fetched the narrow's whole history
      // or we've filled the screen with visible messages,
      // without needing user scroll input between iterations.
      //
      // The right time for the "if-needed" check is
      // after the current model change has been laid out
      // and the scroll metrics have been updated,
      // so that when we receive and lay out a screenful of messages,
      // we don't fetch again unnecessarily.
      // That's why we do it in a post-frame callback.
      _fetchMoreIfNeeded(scrollController.position);
    });

    if (!_autofocusDecided && model.fetched
        && (model.messages.isNotEmpty || (model.haveOldest && model.haveNewest))) {
      _autofocusDecided = true;
      if (model.messages.isEmpty) {
        // If there are no messages to show in the whole history,
        // opening the keyboard won't be bothersome and could be helpful.
        // It's definitely helpful if we got here from the new-DM page.
        MessageListPage.ancestorOf(context)
          .composeBoxState?.controller.requestFocusIfUnfocused();
      }
    }
  }

  /// Find the range of message IDs on screen, as a (first, last) tuple,
  /// or null if no messages are onscreen.
  ///
  /// A message is considered onscreen if its bottom edge is in the viewport.
  ///
  /// Ignores outbox messages.
  (int, int)? _findMessagesInViewport() {
    final scrollViewElement = _scrollViewKey.currentContext as Element;
    final scrollViewRenderObject = scrollViewElement.renderObject as RenderBox;

    int? first;
    int? last;
    void visit(Element element) {
      final widget = element.widget;
      switch (widget) {
        case RecipientHeader():
        case DateSeparator():
        case MarkAsReadWidget():
          // MessageItems won't be descendants of these
          return;

        case MessageItem(item: MessageListOutboxMessageItem()):
          return; // ignore outbox

        case MessageItem(item: MessageListMessageItem(:final message)):
          final isInViewport = _isMessageItemInViewport(
            element, scrollViewRenderObject: scrollViewRenderObject);
          if (isInViewport) {
            if (first == null) {
              assert(last == null);
              first = message.id;
              last = message.id;
              return;
            }
            if (message.id < first!) {
              first = message.id;
            }
            if (last! < message.id) {
              last = message.id;
            }
          }
          return; // no need to look for more MessageItems inside this one

        default:
          element.visitChildElements(visit);
      }
    }
    scrollViewElement.visitChildElements(visit);

    if (first == null) {
      assert(last == null);
      return null;
    }
    return (first!, last!);
  }

  bool _isMessageItemInViewport(
    Element element, {
    required RenderBox scrollViewRenderObject,
  }) {
    assert(element.widget is MessageItem
      && (element.widget as MessageItem).item is MessageListMessageItem);
    final viewportHeight = scrollViewRenderObject.size.height;

    final messageRenderObject = element.renderObject as RenderBox;

    final messageBottom = messageRenderObject.localToGlobal(
      Offset(0, messageRenderObject.size.height),
      ancestor: scrollViewRenderObject).dy;

    return 0 < messageBottom && messageBottom <= viewportHeight;
  }

  (int, int)? _messagesRecentlyInViewport;

  void _markReadFromScroll() {
    final currentRange = _findMessagesInViewport();
    if (currentRange == null) return;

    final (currentFirst, currentLast) = currentRange;
    final (prevFirst, prevLast) = _messagesRecentlyInViewport ?? (null, null);

    // ("Hull" as in the "convex hull" around the old and new ranges.)
    final firstOfHull = switch ((prevFirst, currentFirst)) {
      (int previous, int current) => previous < current ? previous : current,
      (           _, int current) => current,
    };

    final lastOfHull = switch ((prevLast, currentLast)) {
      (int previous, int current) => previous > current ? previous : current,
      (           _, int current) => current,
    };

    final sublist = model.getMessagesRange(firstOfHull, lastOfHull);
    if (sublist == null) {
      _messagesRecentlyInViewport = null;
      return;
    }
    model.store.markReadFromScroll(sublist.map((message) => message.id));

    _messagesRecentlyInViewport = currentRange;
  }

  bool _effectiveMarkReadOnScroll() {
    if (!MessageListPage.debugEnableMarkReadOnScroll) return false;
    return widget.markReadOnScroll
      ?? GlobalStoreWidget.settingsOf(context).markReadOnScrollForNarrow(widget.narrow);
  }

  void _fetchMoreIfNeeded(ScrollMetrics scrollMetrics) {
    if (scrollMetrics.extentBefore < kFetchMessagesBufferPixels) {
      model.fetchOlder();
    }
    if (scrollMetrics.extentAfter < kFetchMessagesBufferPixels) {
      model.fetchNewer();
    }
  }

  void _handleScrollMetrics(ScrollMetrics scrollMetrics) {
    if (_effectiveMarkReadOnScroll()) {
      _markReadFromScroll();
    }

    if (scrollMetrics.extentAfter == 0) {
      _scrollToBottomVisible.value = false;
    } else {
      _scrollToBottomVisible.value = true;
    }

    // During a fling-scroll, this runs from the fling's animation tick,
    // in the `transientCallbacks` phase, before this frame's layout
    // updates the scroll metrics to account for any just-arrived messages.
    // Deciding to fetch from those stale metrics would fire an additional
    // fetch (#2104), so defer the decision to a post-frame callback,
    // after layout, when the metrics are fresh.
    if (SchedulerBinding.instance.schedulerPhase == .transientCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (scrollController.hasClients) {
          // Read the now-fresh metrics, not the stale captured `scrollMetrics`.
          _fetchMoreIfNeeded(scrollController.position);
        }
      });
    } else {
      _fetchMoreIfNeeded(scrollMetrics);
    }
  }

  void _scrollChanged() {
    _handleScrollMetrics(scrollController.position);
  }

  bool _handleScrollMetricsNotification(ScrollMetricsNotification notification) {
    if (notification.depth > 0) {
      // This notification came from some Viewport nested more deeply than the
      // one for the message list itself (e.g., from a CodeBlock).  Ignore it.
      return true;
    }

    _handleScrollMetrics(notification.metrics);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!model.fetched) return const Center(child: CircularProgressIndicator());

    if (model.items.isEmpty && model.haveNewest && model.haveOldest) {
      return _EmptyMessageListPlaceholder(narrow: widget.narrow);
    }

    // Pad the left and right insets, for small devices in landscape.
    return ReadTicksScope(ticks: _readTicks!, child: SafeArea(
      // Don't let this be the place we pad the bottom inset. When there's
      // no compose box, we want to let the message-list content
      // and the scroll-to-bottom button avoid it.
      // TODO(#311) Remove as unnecessary if we do a bottom nav.
      //   The nav will pad the bottom inset, and an ancestor of this widget
      //   will have a `MediaQuery.removePadding` with `removeBottom: true`.
      bottom: false,

      // Horizontally, on wide screens, this Center grows the SafeArea
      // to position its padding over the device insets and centers content.
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: MessageListPage.maxContentWidth),
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _handleScrollMetricsNotification,
            child: Stack(
              children: <Widget>[
                _buildListView(context),
                PositionedDirectional(
                  bottom: 0,
                  end: 0,
                  // TODO(#311) SafeArea shouldn't be needed if we have a
                  //   bottom nav; that will pad the bottom inset. Remove it,
                  //   and the mention of bottom-inset handling in
                  //   MessageList's dartdoc.
                  child: SafeArea(
                    child: ScrollToBottomButton(
                      model: model,
                      scrollController: scrollController,
                      visible: _scrollToBottomVisible))),
              ]))))));
  }

  Widget _buildListView(BuildContext context) {
    const centerSliverKey = ValueKey('center sliver');

    // The list has two slivers: a top sliver growing upward,
    // and a bottom sliver growing downward.
    // Each sliver has some of the items from `model.items`.
    final totalItems = model.items.length;
    final topItems = model.middleItem;
    final bottomItems = totalItems - topItems;

    // The top sliver has its child 0 as the item just before the
    // sliver boundary, child 1 as the item before that, and so on.
    Widget topSliver = SliverStickyHeaderList(
      headerPlacement: HeaderPlacement.scrollingStart,
      delegate: SliverChildBuilderDelegate(
        // To preserve state across rebuilds for individual [MessageItem]
        // widgets as the size of [MessageListView.items] changes we need
        // to match old widgets by their key to their new position in
        // the list.
        //
        // The keys are of type [ValueKey] with a value of [Message.id]
        // and here we use a O(log n) binary search method. This could
        // be improved but for now it only triggers for materialized
        // widgets. As a simple test, flinging through Combined feed in
        // CZO on a Pixel 5, this only runs about 10 times per rebuild
        // and the timing for each call is <100 microseconds.
        //
        // Non-message items (e.g., start and end markers) that do not
        // have state that needs to be preserved have not been given keys
        // and will not trigger this callback.
        findChildIndexCallback: (Key key) {
          final messageId = (key as ValueKey<int>).value;
          final itemIndex = model.findItemWithMessageId(messageId);
          if (itemIndex == -1) return null;
          final childIndex = totalItems - 1 - (itemIndex + bottomItems);
          if (childIndex < 0) return null;
          return childIndex;
        },
        childCount: topItems + 1,
        (context, childIndex) {
          if (childIndex == topItems) return _buildStartCap();

          final itemIndex = totalItems - 1 - (childIndex + bottomItems);
          final data = model.items[itemIndex];
          final item = _buildItem(data, isLastInFeed: itemIndex == totalItems - 1);
          return item;
        }));

    // The bottom sliver has its child 0 as the item just after the
    // sliver boundary (just after child 0 of the top sliver),
    // its child 1 as the next item after that, and so on.
    Widget bottomSliver = SliverStickyHeaderList(
      key: centerSliverKey,
      headerPlacement: HeaderPlacement.scrollingStart,
      delegate: SliverChildBuilderDelegate(
        // To preserve state across rebuilds for individual [MessageItem]
        // widgets as the size of [MessageListView.items] changes we need
        // to match old widgets by their key to their new position in
        // the list.
        //
        // The keys are of type [ValueKey] with a value of [Message.id]
        // and here we use a O(log n) binary search method. This could
        // be improved but for now it only triggers for materialized
        // widgets. As a simple test, flinging through All Messages in
        // CZO on a Pixel 5, this only runs about 10 times per rebuild
        // and the timing for each call is <100 microseconds.
        //
        // Non-message items (e.g., start and end markers) that do not
        // have state that needs to be preserved have not been given keys
        // and will not trigger this callback.
        findChildIndexCallback: (Key key) {
          final messageId = (key as ValueKey<int>).value;
          final itemIndex = model.findItemWithMessageId(messageId);
          if (itemIndex == -1) return null;
          final childIndex = itemIndex - topItems;
          if (childIndex < 0) return null;
          return childIndex;
        },
        childCount: bottomItems + 1,
        (context, childIndex) {
          if (childIndex == bottomItems) return _buildEndCap();

          final itemIndex = topItems + childIndex;
          final data = model.items[itemIndex];
          return _buildItem(data, isLastInFeed: itemIndex == totalItems - 1);
        }));

    if (!ComposeBox.hasComposeBox(widget.narrow)) {
      // TODO(#311) If we have a bottom nav, it will pad the bottom inset,
      //   and this can be removed; also remove mention in MessageList dartdoc
      bottomSliver = SliverSafeArea(key: bottomSliver.key, sliver: bottomSliver);
      topSliver = MediaQuery.removePadding(context: context,
        // In the top sliver, forget the bottom inset;
        // we're having the bottom sliver take care of it.
        removeBottom: true,
        // (Also forget the left and right insets; the outer SafeArea, above,
        // does that, but the `context` we're passing to this `removePadding`
        // is from outside that SafeArea, so we need to repeat it.)
        removeLeft: true, removeRight: true,
        child: topSliver);
    }

    return MessageListScrollView(
      key: _scrollViewKey,

      // TODO: Offer `ScrollViewKeyboardDismissBehavior.interactive` (or
      //   similar) if that is ever offered:
      //     https://github.com/flutter/flutter/issues/57609#issuecomment-1355340849
      keyboardDismissBehavior: switch (Theme.of(context).platform) {
        // This seems to offer the only built-in way to close the keyboard
        // on iOS. It's not ideal; see TODO above.
        TargetPlatform.iOS => ScrollViewKeyboardDismissBehavior.onDrag,
        // The Android keyboard seems to have a built-in close button.
        _ => ScrollViewKeyboardDismissBehavior.manual,
      },

      controller: scrollController,
      semanticChildCount: totalItems, // TODO(#537): what's the right value for this?
      center: centerSliverKey,
      paintOrder: SliverPaintOrder.firstIsTop,

      slivers: [
        topSliver,
        bottomSliver,
      ]);
  }

  Widget _buildStartCap() {
    // If we're done fetching older messages, show that.
    // Else if we're busy with fetching, then show a loading indicator.
    //
    // This applies even if the fetch is over, but failed, and we're still
    // in backoff from it; and even if the fetch is/was for the other direction.
    // The loading indicator really means "busy, working on it"; and that's the
    // right summary even if the fetch is internally queued behind other work.
    return model.haveOldest ? const SizedBox(height: 4)
      : model.busyFetchingMore ? const _MessageListLoadingMore()
      : const SizedBox.shrink();
  }

  Widget _buildEndCap() {
    if (model.haveNewest) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // A chat is marked as read by looking at it.
        if (widget.narrow is MentionsNarrow)
          MarkAsReadWidget(narrow: widget.narrow),
        const SizedBox(height: 10),
      ]);
    } else if (model.busyFetchingMore) {
      // See [_buildStartCap] for why this condition shows a loading indicator.
      return const _MessageListLoadingMore();
    } else {
      return SizedBox.shrink();
    }
  }

  Widget _buildItem(MessageListItem data, {required bool isLastInFeed}) {
    switch (data) {
      case MessageListRecipientHeaderItem():
        final header = RecipientHeader(message: data.message, narrow: widget.narrow);
        return StickyHeaderItem(allowOverflow: true,
          header: header, child: header);
      case MessageListDateSeparatorItem():
        final header = RecipientHeader(message: data.message, narrow: widget.narrow);
        return StickyHeaderItem(allowOverflow: true,
          header: header,
          child: DateSeparator(message: data.message));
      case MessageListMessageItem():
        final header = RecipientHeader(message: data.message, narrow: widget.narrow);
        return MessageItem(
          key: ValueKey(data.message.id),
          narrow: widget.narrow,
          header: header,
          isLastInFeed: isLastInFeed,
          item: data);
      case MessageListOutboxMessageItem():
        final header = RecipientHeader(message: data.message, narrow: widget.narrow);
        return MessageItem(
          narrow: widget.narrow,
          header: header,
          isLastInFeed: isLastInFeed,
          item: data);
    }
  }
}

class _EmptyMessageListPlaceholder extends StatelessWidget {
  const _EmptyMessageListPlaceholder({required this.narrow});

  final Narrow narrow;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final zulipLocalizations = ZulipLocalizations.of(context);

    switch (narrow) {
      case CombinedFeedNarrow():
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListCombinedFeed);

      case ChannelNarrow(:final channelId) || TopicNarrow(:final channelId):
        final channel = store.streams[channelId];
        if (channel == null) {
          return PageBodyEmptyContentPlaceholder(
            header: zulipLocalizations.emptyMessageListChannelUnavailable);
        } else if (!store.selfHasContentAccess(channel)) {
          return PageBodyEmptyContentPlaceholder(
            header: 'Only members can see this group');
        } else {
          return PageBodyEmptyContentPlaceholder(
            header: zulipLocalizations.emptyMessageList);
        }

      case DmNarrow(:final otherRecipientIds) when otherRecipientIds.isEmpty:
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListSelfDmHeader,
          message: zulipLocalizations.emptyMessageListSelfDmMessage);

      case DmNarrow(:final otherRecipientIds) when otherRecipientIds.length == 1:
        final user = store.getUser(otherRecipientIds.single);
        switch (user) {
          case null:
            return PageBodyEmptyContentPlaceholder(
              header: zulipLocalizations.emptyMessageListDmUnknownUser);
          case User(isActive: false):
            return PageBodyEmptyContentPlaceholder(
              header: zulipLocalizations.emptyMessageListDmDeactivatedUser(
                store.userDisplayName(user.userId, replaceIfMuted: false)));
          case User():
            final displayName = store.userDisplayName(user.userId, replaceIfMuted: false);
            return PageBodyEmptyContentPlaceholder(
              header: zulipLocalizations.emptyMessageListDm(displayName),
              message: store.isUserMuted(user.userId)
                ? null
                : zulipLocalizations.emptyMessageListDmStartConversation);
        }

      case DmNarrow(:final otherRecipientIds)
          when otherRecipientIds.any((userId) {
            final user = store.getUser(userId);
            return user != null && !user.isActive;
          }):
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListGroupDmDeactivatedUser);

      case DmNarrow():
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListGroupDm,
          message: zulipLocalizations.emptyMessageListDmStartConversation);

      case MentionsNarrow():
        return PageBodyEmptyContentPlaceholder(
          header: 'No one has mentioned you yet',
          message: zulipLocalizations.emptyMessageListMentionsMessage);

      case StarredMessagesNarrow():
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListStarredHeader,
          message: 'Hold a message and choose Star to keep it here.');

      case KeywordSearchNarrow():
        return PageBodyEmptyContentPlaceholder(
          header: zulipLocalizations.emptyMessageListSearch);
    }
  }
}

class _MessageListLoadingMore extends StatelessWidget {
  const _MessageListLoadingMore();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 16.0),
        child: CircularProgressIndicator())); // TODO perhaps a different indicator
  }
}

class ScrollToBottomButton extends StatelessWidget {
  const ScrollToBottomButton({
    super.key,
    required this.model,
    required this.scrollController,
    required this.visible,
  });

  final MessageListView model;
  final MessageListScrollController scrollController;
  final ValueNotifier<bool> visible;

  void _scrollToBottom() {
    if (model.haveNewest) {
      // Scrolling smoothly from here to the bottom won't require any requests
      // to the server.
      // It also probably isn't *that* far away: the user must have scrolled
      // here from there (or from near enough that a fetch reached there),
      // so scrolling back there -- at top speed -- shouldn't take too long.
      // Go for it.
      scrollController.position.scrollToEnd();
    } else {
      // This message list doesn't have the messages for the bottom of history.
      // There could be quite a lot of history between here and there --
      // for example, at first unread in the combined feed or a busy channel,
      // for a user who has some old unreads going back months and years.
      // In that case trying to scroll smoothly to the bottom is hopeless.
      //
      // Given that there were at least 100 messages between this message list's
      // initial anchor and the end of history (or else `fetchInitial` would
      // have reached the end at the outset), that situation is very likely.
      // Even if the end is close by, it's at least one fetch away.
      // Instead of scrolling, jump to the end, which is always just one fetch.
      model.jumpToEnd();
    }
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (BuildContext context, bool value, Widget? child) {
        return (value && child != null) ? child : const SizedBox.shrink();
      },
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: IconButton(
          tooltip: zulipLocalizations.scrollToBottomTooltip,
          icon: const Icon(Icons.keyboard_double_arrow_down_rounded),
          iconSize: 22,
          style: IconButton.styleFrom(
            backgroundColor: NvColors.of(context).paper,
            foregroundColor: NvColors.of(context).muted,
            elevation: 2, shadowColor: Colors.black54),
          onPressed: _scrollToBottom)));
  }
}

class MarkAsReadWidget extends StatefulWidget {
  const MarkAsReadWidget({super.key, required this.narrow});

  final Narrow narrow;

  @override
  State<MarkAsReadWidget> createState() => _MarkAsReadWidgetState();
}

class _MarkAsReadWidgetState extends State<MarkAsReadWidget> with PerAccountStoreAwareStateMixin {
  Unreads? unreadsModel;

  bool _loading = false;

  void _unreadsModelChanged() {
    setState(() {
      // The actual state lives in [unreadsModel].
    });
  }

  @override
  void onNewStore() {
    final newStore = PerAccountStoreWidget.of(context);
    unreadsModel?.removeListener(_unreadsModelChanged);
    unreadsModel = newStore.unreads..addListener(_unreadsModelChanged);
  }

  @override
  void dispose() {
    unreadsModel?.removeListener(_unreadsModelChanged);
    super.dispose();
  }

  void _handlePress(BuildContext context) async {
    if (!context.mounted) return;
    setState(() => _loading = true);
    await ZulipAction.markNarrowAsRead(context, widget.narrow);
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final unreadCount = unreadsModel!.countInNarrow(widget.narrow);
    final shouldHide = unreadCount == 0;

    final messageListTheme = MessageListTheme.of(context);

    return IgnorePointer(
      ignoring: shouldHide,
      child: MarkAsReadAnimation(
        loading: _loading,
        hidden: shouldHide,
        child: SizedBox(width: double.infinity,
          // Design referenced from:
          //   https://www.figma.com/file/1JTNtYo9memgW7vV6d0ygq/Zulip-Mobile?type=design&node-id=132-9684&mode=design&t=jJwHzloKJ0TMOG4M-0
          child: Padding(
            // vertical padding adjusted for tap target height (48px) of button
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10 - ((48 - 38) / 2)),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                splashFactory: NoSplash.splashFactory,
                minimumSize: const Size.fromHeight(38),
                textStyle:
                  // Restate [FilledButton]'s default, which inherits from
                  // [zulipTypography]…
                  Theme.of(context).textTheme.labelLarge!
                    // …then clobber some attributes to follow Figma:
                    .merge(TextStyle(
                      fontSize: 18,
                      letterSpacing: proportionalLetterSpacing(context,
                        kButtonTextLetterSpacingProportion, baseFontSize: 18),
                      height: (23 / 18))
                    .merge(weightVariableTextStyle(context, wght: 400))),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
              ).copyWith(
                // Give the buttons a constant color regardless of whether their
                // state is disabled, pressed, etc.  We handle those states
                // separately, via MarkAsReadAnimation.
                foregroundColor: const WidgetStatePropertyAll(Colors.white),
                iconColor: const WidgetStatePropertyAll(Colors.white),
                backgroundColor: WidgetStatePropertyAll(messageListTheme.unreadMarker),
              ),
              onPressed: _loading ? null : () => _handlePress(context),
              icon: const Icon(ZulipIcons.message_checked),
              label: Text(zulipLocalizations.markAllAsReadLabel))))));
  }
}

class MarkAsReadAnimation extends StatefulWidget {
  final bool loading;
  final bool hidden;
  final Widget child;

  const MarkAsReadAnimation({
    super.key,
    required this.loading,
    required this.hidden,
    required this.child
  });

  @override
  State<MarkAsReadAnimation> createState() => _MarkAsReadAnimationState();
}

class _MarkAsReadAnimationState extends State<MarkAsReadAnimation> {
  bool _isPressed = false;

  void _setIsPressed(bool isPressed) {
    setState(() {
      _isPressed = isPressed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _setIsPressed(true),
      onTapUp: (_) => _setIsPressed(false),
      onTapCancel: () => _setIsPressed(false),
      child: AnimatedScale(
        scale: _isPressed ? 0.95 : 1,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: widget.hidden ? 0 : widget.loading ? 0.5 : 1,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
          child: widget.child)));
  }
}

/// The day of the messages below, or, above messages from different chats as
/// in search results, the chat's name.
class RecipientHeader extends StatelessWidget {
  const RecipientHeader({super.key, required this.message, required this.narrow});

  final MessageBase message;
  final Narrow narrow;

  @override
  Widget build(BuildContext context) {
    if (narrow is ChannelNarrow || narrow is DmNarrow) {
      // Within one chat, this stays at the top to show the day.
      return DateSeparator(message: message);
    }
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final chat = switch (message.conversation) {
      StreamConversation(:final streamId) => ChannelNarrow(streamId),
      DmConversation() && final conversation =>
        DmNarrow.ofConversation(conversation, selfUserId: store.selfUserId),
    };
    return Material(
      color: colors.paper,
      child: InkWell(
        onTap: () => Navigator.push(context,
          MessageListPage.buildRoute(context: context, narrow: chat)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(children: [
            ChatAvatar(narrow: chat, size: 28),
            const SizedBox(width: 10),
            Expanded(child: Text(chatName(store, chat),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600,
                color: colors.ink))),
            Text(formatChatTime(store, context, message.timestamp),
              style: TextStyle(fontSize: 12.5, color: colors.muted)),
          ]))));
  }
}

/// The day on which the messages below were sent.
class DateSeparator extends StatelessWidget {
  const DateSeparator({super.key, required this.message});

  final MessageBase message;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return Center(child: Container(
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [BoxShadow(color: colors.bubbleShadow, blurRadius: 1,
          offset: const Offset(0, 1))]),
      child: DateText(fontSize: 12.5, height: 1.3, timestamp: message.timestamp)));
  }
}

class MessageItem extends StatelessWidget {
  const MessageItem({
    super.key,
    required this.narrow,
    required this.item,
    required this.header,
    required this.isLastInFeed,
  });

  final Narrow narrow;
  final MessageListMessageBaseItem item;
  final Widget header;
  final bool isLastInFeed;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    final child = switch (item) {
      MessageListMessageItem() => MessageWithPossibleSender(
        narrow: narrow,
        item: item),
      MessageListOutboxMessageItem() => OutboxBubble(item: item),
    };
    return StickyHeaderItem(
      allowOverflow: !item.isLastInBlock,
      header: header,
      child: child);
  }
}

class DateText extends StatelessWidget {
  const DateText({
    super.key,
    required this.fontSize,
    required this.height,
    required this.timestamp,
  });

  final double fontSize;
  final double height;
  final int timestamp;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final messageListTheme = MessageListTheme.of(context);
    final zulipLocalizations = ZulipLocalizations.of(context);
    final formattedTimestamp = MessageTimestampStyle.dateOnlyRelative.format(
      timestamp,
      now: ZulipBinding.instance.utcNow().toLocal(),
      twentyFourHourTimeMode: store.userSettings.twentyFourHourTime,
      zulipLocalizations: zulipLocalizations)!;
    return Text(
      style: TextStyle(
        color: messageListTheme.labelTime,
        fontSize: fontSize,
        height: height,
      ),
      formattedTimestamp);
  }
}

class SenderRow extends StatelessWidget {
  const SenderRow({super.key, required this.message, required this.timestampStyle});

  final MessageBase message;
  final MessageTimestampStyle timestampStyle;

  bool _showAsMuted(BuildContext context, PerAccountStore store) {
    final message = this.message;
    if (!store.isUserMuted(message.senderId)) return false;
    if (message is! Message) return false; // i.e., if an outbox message
    final revealedMutedMessagesState =
      MessageListPage.maybeRevealedMutedMessagesOf(context);
    // The "unrevealed" state only exists in the message list,
    // and we show a sender row in at least one place outside the message list
    // (the message action sheet).
    if (revealedMutedMessagesState == null) return false;
    return !revealedMutedMessagesState.isMutedMessageRevealed(message.id);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final store = PerAccountStoreWidget.of(context);
    final messageListTheme = MessageListTheme.of(context);
    final designVariables = DesignVariables.of(context);

    final sender = store.getUser(message.senderId);
    final timestamp = timestampStyle
      .format(message.timestamp,
        now: DateTime.now(),
        twentyFourHourTimeMode: store.userSettings.twentyFourHourTime,
        zulipLocalizations: zulipLocalizations);

    final showAsMuted = _showAsMuted(context, store);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: localizedTextBaseline(context),
        children: [
          Flexible(
            child: GestureDetector(
              onTap: () => showAsMuted ? null : Navigator.push(context,
                ProfilePage.buildRoute(context: context,
                  userId: message.senderId)),
              child: Row(
                children: [
                  Avatar(
                    size: 32,
                    borderRadius: 3,
                    showPresence: false,
                    replaceIfMuted: showAsMuted,
                    userId: message.senderId),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(message is Message
                        ? store.senderDisplayName(message as Message,
                            replaceIfMuted: showAsMuted)
                        : store.userDisplayName(message.senderId),
                      style: TextStyle(
                        fontSize: 18,
                        height: (22 / 18),
                        color: showAsMuted
                          ? designVariables.title.withFadedAlpha(0.5)
                          : designVariables.title,
                      ).merge(weightVariableTextStyle(context, wght: 600)),
                      overflow: TextOverflow.ellipsis)),
                  UserStatusEmoji(userId: message.senderId, size: 18,
                    padding: const EdgeInsetsDirectional.only(start: 5.0)),
                  if (sender?.isBot ?? false) ...[
                    const SizedBox(width: 5),
                    Icon(
                      ZulipIcons.bot,
                      size: 15,
                      color: messageListTheme.senderBotIcon,
                    ),
                  ],
                ]))),
          if (timestamp != null) ...[
            const SizedBox(width: 4),
            Text(timestamp,
              style: TextStyle(
                color: messageListTheme.labelTime,
                fontSize: 16,
                height: (18 / 16),
                fontFeatures: const [FontFeature.enable('c2sc'), FontFeature.enable('smcp')],
              ).merge(weightVariableTextStyle(context))),
          ],
        ]));
  }
}

enum MessageTimestampStyle {
  none,
  dateOnlyRelative,
  timeOnly,

  // TODO(#45): E.g. "Yesterday at 4:47 PM"; see details in #45
  lightbox,

  /// The longest format, with full date and time as numbers, not "Today"/etc.
  ///
  /// For UI contexts focused just on the one message,
  /// or as a tooltip on a shorter-formatted timestamp.
  ///
  /// The detail won't always be needed, but this format makes mental timezone
  /// conversions easier, which is helpful when the user is thinking about
  /// business hours on a different continent,
  /// or traveling and they know their device timezone setting is wrong, etc.
  // TODO(design) show "Today"/etc. after all? Discussion:
  //   https://github.com/zulip/zulip-flutter/pull/1624#issuecomment-3050296488
  full,
  ;

  static String _formatDateOnlyRelative(
    DateTime dateTime, {
    required DateTime now,
    required ZulipLocalizations zulipLocalizations,
  }) {
    assert(!dateTime.isUtc && !now.isUtc,
      '`dateTime` and `now` need to be in local time.');

    if (dateTime.year == now.year &&
        dateTime.month == now.month &&
        dateTime.day == now.day) {
      return zulipLocalizations.today;
    }

    final yesterday = now
      .copyWith(hour: 12, minute: 0, second: 0, millisecond: 0, microsecond: 0)
      .add(const Duration(days: -1));
    if (dateTime.year == yesterday.year &&
        dateTime.month == yesterday.month &&
        dateTime.day == yesterday.day) {
      return zulipLocalizations.yesterday;
    }

    // If it is Dec 1 and you see a label that says `Dec 2`
    // it could be misinterpreted as Dec 2 of the previous
    // year. For times in the future, those still on the
    // current day will show as today (handled above) and
    // any dates beyond that show up with the year.
    if (dateTime.year == now.year && dateTime.isBefore(now)) {
      return DateFormat.MMMd().format(dateTime);
    } else {
      return DateFormat.yMMMd().format(dateTime);
    }
  }

  // Since https://github.com/flutter/flutter/commit/3ea161909,
  // DateFormat with 'j'-prefix pattern (used by locale default patterns below)
  // emits U+202F (NARROW NO-BREAK SPACE) character as a separator between time
  // and its period (AM/PM), instead of the space character.
  // So, do the same for other 12-hour formats here.
  static final _timeFormat12 =                       DateFormat('h:mm\u{202F}aa');
  static final _timeFormat24 =                       DateFormat('Hm');
  static final _timeFormatLocaleDefault =            DateFormat('jm');
  static final _timeFormat12WithSeconds =            DateFormat('h:mm:ss\u{202F}aa');
  static final _timeFormat24WithSeconds =            DateFormat('Hms');
  static final _timeFormatLocaleDefaultWithSeconds = DateFormat('jms');

  static DateFormat _resolveTimeFormat(TwentyFourHourTimeMode mode) => switch (mode) {
    TwentyFourHourTimeMode.twelveHour => _timeFormat12,
    TwentyFourHourTimeMode.twentyFourHour => _timeFormat24,
    TwentyFourHourTimeMode.localeDefault => _timeFormatLocaleDefault,
  };

  static DateFormat _resolveTimeFormatWithSeconds(TwentyFourHourTimeMode mode) => switch (mode) {
    TwentyFourHourTimeMode.twelveHour => _timeFormat12WithSeconds,
    TwentyFourHourTimeMode.twentyFourHour => _timeFormat24WithSeconds,
    TwentyFourHourTimeMode.localeDefault => _timeFormatLocaleDefaultWithSeconds,
  };

  /// Format a [Message.timestamp] for this mode.
  // TODO(i18n): locale-specific formatting (see #45 for a plan with ffi)
  String? format(
    int messageTimestamp, {
    required DateTime now,
    required ZulipLocalizations zulipLocalizations,
    required TwentyFourHourTimeMode twentyFourHourTimeMode,
  }) {
    final asDateTime = dateTimeFromTimestamp(messageTimestamp);

    switch (this) {
      case none:     return null;
      case dateOnlyRelative:
        return _formatDateOnlyRelative(asDateTime,
          now: now, zulipLocalizations: zulipLocalizations);
      case timeOnly:
        return _resolveTimeFormat(twentyFourHourTimeMode).format(asDateTime);
      case lightbox:
        return DateFormat
          .yMMMd()
          .addPattern(_resolveTimeFormatWithSeconds(twentyFourHourTimeMode).pattern)
          .format(asDateTime);
      case full:
        return DateFormat
          .yMMMd()
          .addPattern(_resolveTimeFormat(twentyFourHourTimeMode).pattern)
          .format(asDateTime);
    }
  }
}

/// A message in its bubble, with what happens when it is touched.
class MessageWithPossibleSender extends StatelessWidget {
  const MessageWithPossibleSender({
    super.key,
    required this.narrow,
    required this.item,
  });

  final Narrow narrow;
  final MessageListMessageItem item;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final message = item.message;

    final tapOpensConversation = switch (narrow) {
      CombinedFeedNarrow()
        || ChannelNarrow()
        || TopicNarrow()
        || DmNarrow() => false,
      MentionsNarrow()
        || StarredMessagesNarrow()
        || KeywordSearchNarrow() => true,
    };

    final showAsMuted = store.isUserMuted(message.senderId)
      && !MessageListPage.maybeRevealedMutedMessagesOf(context)!
                         .isMutedMessageRevealed(message.id);
    if (showAsMuted) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: ZulipWebUiKitButton(
            label: ZulipLocalizations.of(context).revealButtonLabel,
            icon: ZulipIcons.eye,
            size: ZulipWebUiKitButtonSize.small,
            intent: ZulipWebUiKitButtonIntent.neutral,
            attention: ZulipWebUiKitButtonAttention.minimal,
            onPressed: () {
              MessageListPage.ancestorOf(context).revealMutedMessage(message.id);
            })));
    }

    final editMessageErrorStatus = store.getEditMessageErrorStatus(message.id);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: tapOpensConversation
        ? () => unawaited(Navigator.push(context,
            MessageListPage.buildRoute(context: context,
              narrow: SendableNarrow.ofMessage(message, selfUserId: store.selfUserId),
              // TODO(#1655) "this view does not mark messages as read on scroll"
              initAnchorMessageId: message.id)))
        : null,
      onLongPress: () => showMessageActionSheet(context: context, message: message),
      child: MessageBubble(
        item: item,
        narrow: narrow,
        status: editMessageErrorStatus == null ? null
          : _EditMessageStatusRow(messageId: message.id, status: editMessageErrorStatus),
        wrapContent: editMessageErrorStatus == null ? null : (content) {
          content = Opacity(opacity: 0.6, child: content);
          return editMessageErrorStatus
            ? _RestoreEditMessageGestureDetector(messageId: message.id, child: content)
            // Links don't work while the edit is being saved.
            : IgnorePointer(child: content);
        }));
  }
}

class _EditMessageStatusRow extends StatelessWidget {
  const _EditMessageStatusRow({
    required this.messageId,
    required this.status,
  });

  final int messageId;
  final bool status;

  @override
  Widget build(BuildContext context) {
    final designVariables = DesignVariables.of(context);
    final zulipLocalizations = ZulipLocalizations.of(context);

    final baseTextStyle = TextStyle(
      fontSize: 12,
      height: 12 / 12,
      letterSpacing: proportionalLetterSpacing(context,
        0.05, baseFontSize: 12));

    return switch (status) {
      // TODO parse markdown and show new content as local echo?
      false => Padding(
        padding: const EdgeInsets.only(top: 3, bottom: 2),
        child: SizedBox(width: 120, child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 1.5,
          children: [
            Text(
              style: baseTextStyle
                .copyWith(color: designVariables.btnLabelAttLowIntInfo),
              textAlign: TextAlign.end,
              zulipLocalizations.savingMessageEditLabel),
            // TODO instead place within bottom outer padding:
            //   https://github.com/zulip/zulip-flutter/pull/1498#discussion_r2087576108
            LinearProgressIndicator(
              minHeight: 2,
              color: designVariables.foreground.withValues(alpha: 0.5),
              backgroundColor: designVariables.foreground.withValues(alpha: 0.2),
            ),
          ]))),
      true => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: _RestoreEditMessageGestureDetector(
          messageId: messageId,
          child: Text(
            style: baseTextStyle
              .copyWith(color: designVariables.btnLabelAttLowIntDanger),
            textAlign: TextAlign.end,
            zulipLocalizations.savingMessageEditFailedLabel))),
    };
  }
}

class _RestoreEditMessageGestureDetector extends StatelessWidget {
  const _RestoreEditMessageGestureDetector({
    required this.messageId,
    required this.child,
  });

  final int messageId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final composeBoxState = MessageListPage.ancestorOf(context).composeBoxState;
        // TODO(#1518) allow restore-edit-message from any message-list page
        if (composeBoxState == null) return;
        composeBoxState.startEditInteraction(messageId);
      },
      child: child);
  }
}
