import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/binding.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import 'message_list.dart';
import 'store.dart';
import 'user.dart';

const kNvBrand = Color(0xff007c70);

/// The colors of the NIVASKY screens, the same ones as on the web.
class NvColors {
  const NvColors._({
    required this.ink,
    required this.muted,
    required this.paper,
    required this.soft,
    required this.active,
    required this.line,
    required this.accent,
    required this.wallpaper,
    required this.wallpaperDot,
    required this.bubbleShadow,
  });

  static const light = NvColors._(
    ink: Color(0xff172e35),
    muted: Color(0xff64777e),
    paper: Color(0xffffffff),
    soft: Color(0xfff1f5f6),
    active: Color(0xffddf6ef),
    line: Color(0xffe5ebed),
    accent: kNvBrand,
    wallpaper: Color(0xffe9f0ed),
    wallpaperDot: Color(0xffd6e2dd),
    bubbleShadow: Color(0x26000000));

  static const dark = NvColors._(
    ink: Color(0xffe5f3f3),
    muted: Color(0xffa2b9bc),
    paper: Color(0xff16262e),
    soft: Color(0xff233942),
    active: Color(0xff164b45),
    line: Color(0xff2a3d45),
    accent: Color(0xff6fd8c7),
    wallpaper: Color(0xff0f1d23),
    wallpaperDot: Color(0xff1b3039),
    bubbleShadow: Color(0x40000000));

  static NvColors of(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? dark : light;

  final Color ink;
  final Color muted;
  final Color paper;
  final Color soft;
  final Color active;
  final Color line;

  /// The brand color, readable as text on [paper].
  final Color accent;

  final Color wallpaper;
  final Color wallpaperDot;
  final Color bubbleShadow;

  /// The two ticks on a message that was read.
  static const read = Color(0xff34a8eb);

  static const danger = Color(0xffd93f4c);

  static const _names = [
    Color(0xff1f7aec), Color(0xffb4501b), Color(0xff6553aa), Color(0xff0b7c66),
    Color(0xffad4669), Color(0xff8a6a00), Color(0xff2f7d32), Color(0xff00809c),
  ];
  static const _namesDark = [
    Color(0xff7db8ff), Color(0xffffa873), Color(0xffbcaeff), Color(0xff6fd8c7),
    Color(0xffff9dbd), Color(0xffe8c65a), Color(0xff8bd68e), Color(0xff67cfe6),
  ];

  /// The color of a person's name in a group.
  Color nameOf(int userId) =>
    (identical(this, dark) ? _namesDark : _names)[userId % _names.length];
}

/// The round picture of a person, group or channel.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.narrow, required this.size});

  final Narrow narrow;
  final double size;

  static const _tints = [
    (Color(0xffd6ecff), Color(0xff326599)),
    (Color(0xffffead3), Color(0xffaa561f)),
    (Color(0xffe7e2ff), Color(0xff6553aa)),
    (Color(0xffd4f4eb), Color(0xff117865)),
    (Color(0xffffe2eb), Color(0xffad4669)),
  ];

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    if (narrow case DmNarrow(:final otherRecipientIds) when otherRecipientIds.length < 2) {
      return Avatar(size: size, borderRadius: size / 2, showPresence: false,
        userId: otherRecipientIds.firstOrNull ?? store.selfUserId);
    }

    final name = chatName(store, narrow);
    final (background, foreground) =
      _tints[name.isEmpty ? 0 : name.runes.first % _tints.length];
    return SizedBox.square(dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Center(
          child: isBroadcast(store, narrow) && name.isNotEmpty
            ? Text(String.fromCharCode(name.runes.first).toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: TextStyle(color: foreground,
                  fontSize: size * 0.45, height: 1.2))
            : Icon(Icons.groups_rounded, color: foreground, size: size * 0.6))));
  }
}

/// The dotted background behind a chat.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return CustomPaint(
      painter: _WallpaperPainter(colors.wallpaper, colors.wallpaperDot),
      child: child);
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter(this.background, this.dot);

  final Color background;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final paint = Paint()..color = dot;
    for (double y = 9; y < size.height; y += 18) {
      for (double x = 9; x < size.width; x += 18) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_WallpaperPainter oldDelegate) =>
    background != oldDelegate.background || dot != oldDelegate.dot;
}

String formatMessageTime(PerAccountStore store, BuildContext context, int timestamp) =>
  MessageTimestampStyle.timeOnly.format(timestamp,
    now: ZulipBinding.instance.utcNow().toLocal(),
    zulipLocalizations: ZulipLocalizations.of(context),
    twentyFourHourTimeMode: store.userSettings.twentyFourHourTime)!;

int _daysAgo(DateTime date) {
  final now = ZulipBinding.instance.utcNow().toLocal();
  // Days are compared in UTC because a local day can be 23 or 25 hours long.
  return DateTime.utc(now.year, now.month, now.day)
    .difference(DateTime.utc(date.year, date.month, date.day)).inDays;
}

/// When a chat's last message was: a time, "Yesterday", a weekday, or a date.
String formatChatTime(PerAccountStore store, BuildContext context, int timestamp) {
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
  return switch (_daysAgo(date)) {
    <= 0 => formatMessageTime(store, context, timestamp),
    1 => 'Yesterday',
    < 7 => DateFormat.EEEE().format(date),
    _ => DateFormat('dd/MM/yy').format(date),
  };
}

/// "online", "last seen today at 5:40 PM", or null if we don't know.
String? formatLastSeen(PerAccountStore store, BuildContext context, int userId) {
  final user = store.getUser(userId);
  if (user == null || user.isBot) return null;
  final now = ZulipBinding.instance.utcNow();
  if (store.presence.presenceStatusForUser(userId, utcNow: now)
      == PresenceStatus.active) {
    return 'online';
  }
  final timestamp = store.presence.userLastActive(userId);
  if (timestamp == null) return null;
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
  final time = formatMessageTime(store, context, timestamp);
  return switch (_daysAgo(date)) {
    <= 0 => 'last seen today at $time',
    1 => 'last seen yesterday at $time',
    _ => 'last seen ${DateFormat('d MMM').format(date)} at $time',
  };
}

/// Whether the user may create groups and change their members.
bool isNivaskyAdmin(PerAccountStore store) =>
  store.selfUser.role.isAtLeast(UserRole.administrator);

/// Do [action], and show a short message at the bottom if it fails.
Future<bool> tryAction(BuildContext context, Future<void> Function() action, {
  required String failure,
}) async {
  try {
    await action();
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure)));
    }
    return false;
  }
}

/// A white (or dark) block of rows, with a gap above it.
class NvSection extends StatelessWidget {
  const NvSection({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.paper,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(title!,
                style: TextStyle(fontSize: 14, color: colors.muted))),
          ...children,
        ])));
  }
}

/// A settings-like row: an icon, a title and maybe a line below it.
class NvTile extends StatelessWidget {
  const NvTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.danger = false,
    this.accent = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool danger;
  final bool accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      horizontalTitleGap: 20,
      leading: Icon(icon,
        color: danger ? NvColors.danger : accent ? colors.accent : colors.muted),
      title: Text(title, style: TextStyle(fontSize: 16,
        color: danger ? NvColors.danger : colors.ink)),
      subtitle: subtitle == null ? null
        : Text(subtitle!, style: TextStyle(fontSize: 14, color: colors.muted)),
      trailing: trailing,
      onTap: onTap);
  }
}

/// A page with a plain title bar, as used for settings and info pages.
class NvPage extends StatelessWidget {
  const NvPage({super.key, required this.title, required this.children, this.actions});

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NvColors.of(context).soft,
      appBar: AppBar(title: Text(title), actions: actions),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
            children: children))));
  }
}

/// The NIVASKY mark: a white N on a round brand-colored background.
class NivaskyLogo extends StatelessWidget {
  const NivaskyLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size), painter: const _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // The same drawing as images/logo/zulip-icon-circle.svg on the web.
    canvas.scale(size.width / 512);
    canvas.drawCircle(const Offset(256, 256), 256, Paint()..color = kNvBrand);
    canvas.translate(256, 256);
    canvas.skew(-0.1944, 0); // tan(11°)
    canvas.translate(-256, -256);
    canvas.drawPath(
      Path()..addPolygon(const [
        Offset(142, 372), Offset(142, 140), Offset(216, 140), Offset(300, 268),
        Offset(300, 140), Offset(370, 140), Offset(370, 372), Offset(296, 372),
        Offset(212, 244), Offset(212, 372),
      ], true),
      Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => false;
}
