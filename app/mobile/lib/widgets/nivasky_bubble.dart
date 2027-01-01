import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/content.dart';
import '../model/message.dart';
import '../model/message_list.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import 'compose_box.dart';
import 'content.dart';
import 'emoji_reaction.dart';
import 'message_list.dart';
import 'nivasky_ui.dart';
import 'profile.dart';
import 'store.dart';
import 'user.dart';

/// Gives the bubbles below it the ticks of the open chat.
class ReadTicksScope extends InheritedNotifier<ReadTicks> {
  const ReadTicksScope({super.key, required ReadTicks ticks, required super.child})
    : super(notifier: ticks);

  static bool isRead(BuildContext context, int messageId) =>
    context.dependOnInheritedWidgetOfExactType<ReadTicksScope>()
      ?.notifier?.isRead(messageId) ?? false;
}

enum _Tick { none, sending, failed, sent, read }

/// A message in a chat, in its bubble on the left or the right.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.item,
    required this.narrow,
    this.status,
    this.wrapContent,
  });

  final MessageListMessageItem item;
  final Narrow narrow;

  /// A line below the message, such as that its edit wasn't saved.
  final Widget? status;

  final Widget Function(Widget child)? wrapContent;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final message = item.message;
    final mine = message.senderId == store.selfUserId;
    final chat = switch (message.conversation) {
      StreamConversation(:final streamId) => ChannelNarrow(streamId),
      DmConversation() && final conversation =>
        DmNarrow.ofConversation(conversation, selfUserId: store.selfUserId),
    };
    final inGroup = switch (chat) {
      DmNarrow(:final otherRecipientIds) => otherRecipientIds.length > 1,
      _ => !isBroadcast(store, chat),
    };

    final meta = _Meta(
      time: formatMessageTime(store, context, message.timestamp),
      starred: message.flags.contains(MessageFlag.starred),
      edited: message.editState == MessageEditState.edited,
      tick: !mine ? _Tick.none
        : ReadTicksScope.isRead(context, message.id) ? _Tick.read : _Tick.sent);

    final content = item.content;
    final Widget body;
    var forwarded = false;
    QuotedMessage? quote;
    if (content is ZulipContent) {
      var nodes = content.nodes;
      if (nodes.length >= 2 && nodes[0] is ParagraphNode && nodes[1] is QuotationNode) {
        quote = quotedMessageOf(message);
        if (quote != null) nodes = nodes.sublist(2);
      }
      if (nodes.isNotEmpty && _isForwardedMark(nodes.first)) {
        forwarded = true;
        nodes = nodes.sublist(1);
      }
      body = ZulipContentBackgroundDataProvider(
        data: ZulipContentBackgroundData(message: message),
        child: _BubbleContent(nodes: nodes, meta: meta));
    } else {
      body = _WithMeta(meta: meta, placement: _MetaPlacement.below,
        child: MessageContent(message: message, content: content));
    }

    final showAvatar = inGroup && !mine;
    final reactions = message.reactions;
    return SwipeToReply(
      message: message,
      child: Padding(
        padding: EdgeInsetsDirectional.only(top: item.showSender ? 8 : 2,
          start: 8, end: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showAvatar)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: SizedBox(width: 30,
                child: !item.showSender ? null : GestureDetector(
                  onTap: () => Navigator.push(context,
                    ProfilePage.buildRoute(context: context, userId: message.senderId)),
                  child: Avatar(userId: message.senderId, size: 30,
                    borderRadius: 15, showPresence: false)))),
          Expanded(child: Column(
            crossAxisAlignment: mine
              ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              _BubbleFrame(
                mine: mine,
                hasTail: item.showSender,
                children: [
                  if (showAvatar && item.showSender)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 1),
                      child: Text(store.senderDisplayName(message),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: colors.nameOf(message.senderId)))),
                  if (forwarded) const _ForwardedMark(),
                  if (quote != null)
                    QuoteBox(quote: quote, inMyBubble: mine),
                  wrapContent?.call(body) ?? body,
                ]),
              if ((reactions?.total ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: ReactionChipsList(messageId: message.id, reactions: reactions!)),
              ?status,
            ])),
        ])));
  }

  static bool _isForwardedMark(BlockContentNode node) => switch (node) {
    ParagraphNode(nodes: [TextNode(:final text), EmphasisNode(nodes: [
      TextNode(text: 'Forwarded')])]) => text.trim() == '\u{21AA}',
    _ => false,
  };
}

/// A message that is still being sent, or that could not be sent.
class OutboxBubble extends StatelessWidget {
  const OutboxBubble({super.key, required this.item});

  final MessageListOutboxMessageItem item;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final message = item.message;
    final failed = message.state != OutboxMessageState.waiting;
    final markdown = message.contentMarkdown;
    final quote = quoteInMarkdown(markdown);

    final bubble = _BubbleFrame(
      mine: true,
      hasTail: item.showSender,
      children: [
        if (isForwardedMarkdown(markdown)) const _ForwardedMark(),
        if (quote != null) QuoteBox(quote: quote, inMyBubble: true),
        _WithMeta(
          placement: _MetaPlacement.below,
          meta: _Meta(
            time: formatMessageTime(store, context, message.timestamp),
            tick: failed ? _Tick.failed : _Tick.sending),
          child: Text(
            markdownUploadNames(ownMarkdown(markdown)),
            style: ContentTheme.of(context).textStylePlainParagraph)),
      ]);

    return Padding(
      padding: EdgeInsets.only(top: item.showSender ? 8 : 2, left: 8, right: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (!failed) bubble else GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => MessageListPage.ancestorOf(context).composeBoxState
            ?.restoreMessageNotSent(message.localMessageId),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            bubble,
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
              child: Text(ZulipLocalizations.of(context).messageNotSentLabel,
                style: const TextStyle(fontSize: 12.5, color: NvColors.danger))),
          ])),
      ]));
  }
}

class _ForwardedMark extends StatelessWidget {
  const _ForwardedMark();

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.shortcut_rounded, size: 15, color: colors.muted),
      const SizedBox(width: 4),
      Flexible(child: Text('Forwarded',
        style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic,
          color: colors.muted))),
    ]);
  }
}

/// The box that shows what a message answers.
class QuoteBox extends StatelessWidget {
  const QuoteBox({
    super.key,
    required this.quote,
    this.inMyBubble = false,
    this.onClose,
  });

  final QuotedMessage quote;
  final bool inMyBubble;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final senderId = quote.senderId;
    final isSelf = senderId == store.selfUserId;
    final color = isSelf || senderId == null ? colors.accent : colors.nameOf(senderId);
    final messageId = quote.messageId;

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: GestureDetector(
        onTap: messageId == null || onClose != null ? null
          : () => MessageListPage.maybeAncestorOf(context)
              ?.refresh(NumericAnchor(messageId)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            decoration: BoxDecoration(
              color: inMyBubble
                ? Color.alphaBlend(kNvBrand.withValues(alpha: 0.10), colors.active)
                : colors.soft,
              border: BorderDirectional(start: BorderSide(color: color, width: 4))),
            padding: const EdgeInsetsDirectional.fromSTEB(9, 6, 10, 7),
            child: Row(children: [
              Flexible(fit: onClose == null ? FlexFit.loose : FlexFit.tight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 1,
                  children: [
                    Text(isSelf ? 'You' : quote.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, height: 1.3,
                        fontWeight: FontWeight.w600, color: color)),
                    Text(quote.preview,
                      maxLines: onClose == null ? 3 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, height: 1.3, color: colors.muted)),
                  ])),
              if (onClose != null)
                IconButton(
                  tooltip: 'Cancel reply',
                  visualDensity: VisualDensity.compact,
                  color: colors.muted,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: onClose),
            ])))));
  }
}

/// The content of a message, with its time at the end.
class _BubbleContent extends StatelessWidget {
  const _BubbleContent({required this.nodes, required this.meta});

  final List<BlockContentNode> nodes;
  final _Meta meta;

  static bool _isUpload(InlineContentNode node) =>
    node is LinkNode && node.url.contains('/user_uploads/');

  /// The files in a paragraph that has nothing but files, else null.
  static List<LinkNode>? _filesOnly(BlockContentNode node) {
    if (node is! ParagraphNode) return null;
    final files = <LinkNode>[];
    for (final child in node.nodes) {
      if (_isUpload(child)) {
        files.add(child as LinkNode);
      } else if (child is! LineBreakInlineNode
          && !(child is TextNode && child.text.trim().isEmpty)) {
        return null;
      }
    }
    return files.isEmpty ? null : files;
  }

  static bool _isEmojiOnly(BlockContentNode node) => node is ParagraphNode
    && node.nodes.isNotEmpty
    && node.nodes.whereType<UnicodeEmojiNode>().length <= 3
    && node.nodes.every((child) => child is UnicodeEmojiNode
      || (child is TextNode && child.text.trim().isEmpty));

  @override
  Widget build(BuildContext context) {
    final blocks = <Object>[]; // BlockContentNode or List<LinkNode>
    for (final (i, node) in nodes.indexed) {
      final files = _filesOnly(node);
      if (files == null) {
        blocks.add(node);
        continue;
      }
      // The pictures themselves follow, so their names aren't needed.
      final next = i + 1 < nodes.length ? nodes[i + 1] : null;
      final pictures = switch (next) {
        ImagePreviewNodeList(:final imagePreviews) => imagePreviews.length,
        InlineVideoNode() => 1,
        _ => 0,
      };
      if (pictures < files.length) blocks.add(files.sublist(pictures));
    }

    final last = blocks.lastOrNull;
    final isText = last is ParagraphNode && last.nodes.isNotEmpty
      && !(last.nodes.first is LinkNode && last.nodes.last is GlobalTimeNode);
    final isMedia = last is ImagePreviewNodeList || last is InlineVideoNode;
    final emojiOnly = blocks.length == 1 && last is ParagraphNode && _isEmojiOnly(last);

    final width = math.min(MediaQuery.sizeOf(context).width * 0.64, 320.0);
    final style = ContentTheme.of(context).textStylePlainParagraph;
    return _WithMeta(
      meta: meta,
      placement: isText ? _MetaPlacement.inline
        : isMedia ? _MetaPlacement.overlay : _MetaPlacement.below,
      child: BubbleLayout(
        mediaSize: Size(width, width * 0.72),
        lastParagraph: isText ? last : null,
        trailingWidth: isText ? meta.widthIn(context) + 8 : 0,
        child: DefaultTextStyle(
          style: emojiOnly ? style.copyWith(fontSize: 34, height: 1.25) : style,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final block in blocks)
                if (block is BlockContentNode)
                  BlockContentList(nodes: [block])
                else
                  for (final file in block as List<LinkNode>)
                    _FileCard(link: file),
            ]))));
  }
}

class _FileCard extends StatelessWidget {
  const _FileCard({required this.link});

  final LinkNode link;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    final text = link.nodes.whereType<TextNode>().map((node) => node.text).join();
    final name = text.isEmpty ? Uri.decodeComponent(link.url.split('/').last) : text;
    final dot = name.lastIndexOf('.');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: colors.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openMessageLink(context, link.url),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.insert_drive_file_rounded, size: 32, color: colors.accent),
              const SizedBox(width: 10),
              Flexible(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, height: 1.3, color: colors.ink)),
                  if (dot > 0 && name.length - dot <= 6)
                    Text(name.substring(dot + 1).toUpperCase(),
                      style: TextStyle(fontSize: 12, color: colors.muted)),
                ])),
            ])))));
  }
}

/// The time of a message, its ticks and its marks.
class _Meta extends StatelessWidget {
  const _Meta({
    required this.time,
    this.starred = false,
    this.edited = false,
    required this.tick,
    this.onMedia = false,
  });

  final String time;
  final bool starred;
  final bool edited;
  final _Tick tick;
  final bool onMedia;

  _Meta copyOnMedia() => _Meta(time: time, starred: starred, edited: edited,
    tick: tick, onMedia: true);

  static const _style = TextStyle(fontSize: 11.5, height: 1.2);

  String get _text => edited ? 'Edited $time' : time;

  double widthIn(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: _text,
        style: DefaultTextStyle.of(context).style.merge(_style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context))..layout();
    final width = painter.width;
    painter.dispose();
    return width + (starred ? 15 : 0) + (tick == _Tick.none ? 0 : 19);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    final color = onMedia ? Colors.white : colors.muted;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (starred)
        Padding(padding: const EdgeInsetsDirectional.only(end: 2),
          child: Icon(Icons.star_rounded, size: 13, color: color)),
      Text(_text, style: _style.copyWith(color: color)),
      if (tick != _Tick.none)
        Padding(padding: const EdgeInsetsDirectional.only(start: 3),
          child: Icon(
            switch (tick) {
              _Tick.sending => Icons.schedule_rounded,
              _Tick.failed => Icons.error_outline_rounded,
              _Tick.read => Icons.done_all_rounded,
              _ => Icons.done_rounded,
            },
            size: 16,
            semanticLabel: switch (tick) {
              _Tick.sending => 'Sending',
              _Tick.failed => 'Not sent',
              _Tick.read => 'Read',
              _ => 'Sent',
            },
            color: switch (tick) {
              _Tick.read => NvColors.read,
              _Tick.failed => NvColors.danger,
              _ => color,
            })),
    ]);
  }
}

enum _MetaPlacement {
  /// On the last line of the text, which leaves space for it.
  inline,

  /// On top of a picture.
  overlay,

  below,
}

class _WithMeta extends StatelessWidget {
  const _WithMeta({required this.meta, required this.placement, required this.child});

  final _Meta meta;
  final _MetaPlacement placement;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    switch (placement) {
      case _MetaPlacement.inline:
        return Stack(children: [
          child,
          PositionedDirectional(end: 0, bottom: 1, child: meta),
        ]);
      case _MetaPlacement.overlay:
        return Stack(children: [
          child,
          PositionedDirectional(end: 6, bottom: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: meta.copyOnMedia()))),
        ]);
      case _MetaPlacement.below:
        return _WidestChildColumn(children: [
          child,
          Align(alignment: AlignmentDirectional.centerEnd,
            widthFactor: 1, heightFactor: 1, child: meta),
        ]);
    }
  }
}

/// The bubble itself: its color, corners, tail and width.
class _BubbleFrame extends StatelessWidget {
  const _BubbleFrame({
    required this.mine,
    required this.hasTail,
    required this.children,
  });

  final bool mine;
  final bool hasTail;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return LayoutBuilder(builder: (context, constraints) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: math.min(constraints.maxWidth * 0.84, 560)),
      child: CustomPaint(
        painter: _BubblePainter(
          color: mine ? colors.active : colors.paper,
          shadow: colors.bubbleShadow,
          hasTail: hasTail,
          tailOnRight: mine == (Directionality.of(context) == TextDirection.ltr)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 5, 10, 6),
          child: _WidestChildColumn(children: children)))));
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter({
    required this.color,
    required this.shadow,
    required this.hasTail,
    required this.tailOnRight,
  });

  final Color color;
  final Color shadow;
  final bool hasTail;
  final bool tailOnRight;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(12);
    final path = Path()..addRRect(RRect.fromRectAndCorners(Offset.zero & size,
      topLeft: hasTail && !tailOnRight ? Radius.zero : radius,
      topRight: hasTail && tailOnRight ? Radius.zero : radius,
      bottomLeft: radius, bottomRight: radius));
    var bubble = path;
    if (hasTail) {
      final edge = tailOnRight ? size.width : 0.0;
      final out = tailOnRight ? 6.0 : -6.0;
      bubble = Path.combine(PathOperation.union, path,
        Path()
          ..moveTo(edge - out, 0)
          ..lineTo(edge + out, 0)
          ..lineTo(edge, 9)
          ..lineTo(edge - out, 9)
          ..close());
    }
    canvas.drawPath(bubble.shift(const Offset(0, 1)),
      Paint()
        ..color = shadow
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.8));
    canvas.drawPath(bubble, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_BubblePainter oldDelegate) =>
    color != oldDelegate.color || shadow != oldDelegate.shadow
    || hasTail != oldDelegate.hasTail || tailOnRight != oldDelegate.tailOnRight;
}

/// A column as wide as its widest child, to which the others stretch.
class _WidestChildColumn extends MultiChildRenderObjectWidget {
  const _WidestChildColumn({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWidestChildColumn();
}

class _ColumnParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderWidestChildColumn extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ColumnParentData>,
         RenderBoxContainerDefaultsMixin<RenderBox, _ColumnParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ColumnParentData) child.parentData = _ColumnParentData();
  }

  Size _layout(BoxConstraints constraints,
      Size Function(RenderBox child, BoxConstraints constraints) layoutChild,
      {bool position = false}) {
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    double width = constraints.minWidth;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      width = math.max(width, layoutChild(child, loose).width);
    }
    double height = 0;
    final tight = BoxConstraints.tightFor(width: width);
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (position) {
        (child.parentData! as _ColumnParentData).offset = Offset(0, height);
      }
      height += layoutChild(child, tight).height;
    }
    return constraints.constrain(Size(width, height));
  }

  @override
  void performLayout() {
    size = _layout(constraints, position: true, (child, constraints) {
      child.layout(constraints, parentUsesSize: true);
      return child.size;
    });
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
    _layout(constraints, (child, constraints) => child.getDryLayout(constraints));

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
    defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}

/// Lets a message be dragged to the right to answer it.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.message, required this.child});

  final Message message;
  final Widget child;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> {
  static const _trigger = 56.0;

  double _offset = 0;
  bool _dragging = false;

  void _update(DragUpdateDetails details) {
    final was = _offset;
    setState(() => _offset = (_offset + details.delta.dx).clamp(0, _trigger * 1.3));
    if (was < _trigger && _offset >= _trigger) HapticFeedback.lightImpact();
  }

  void _end() {
    final reply = _offset >= _trigger;
    setState(() {
      _dragging = false;
      _offset = 0;
    });
    if (reply) startReply(context, widget.message);
  }

  @override
  Widget build(BuildContext context) {
    final page = MessageListPage.maybeAncestorOf(context);
    if (page == null || !ComposeBox.hasComposeBox(page.narrow)) return widget.child;
    final colors = NvColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => setState(() => _dragging = true),
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: (_) => _end(),
      onHorizontalDragCancel: () => setState(() {
        _dragging = false;
        _offset = 0;
      }),
      child: Stack(alignment: Alignment.centerLeft, children: [
        if (_offset > 0)
          Positioned(left: 12,
            child: Opacity(opacity: (_offset / _trigger).clamp(0, 1),
              child: CircleAvatar(radius: 15, backgroundColor: colors.paper,
                foregroundColor: colors.accent,
                child: const Icon(Icons.reply_rounded, size: 19)))),
        AnimatedContainer(
          duration: _dragging ? Duration.zero : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(_offset, 0, 0),
          child: widget.child),
      ]));
  }
}

/// Show what is being answered above the input, and start typing.
void startReply(BuildContext context, Message message) {
  MessageListPage.maybeAncestorOf(context)?.composeBoxState?.startReply(message);
}
