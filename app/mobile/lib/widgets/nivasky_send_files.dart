import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'compose_box.dart';
import 'nivasky_ui.dart';
import 'page.dart';

/// The chosen files, before they are sent, with a place for a caption.
///
/// Gives the caption, or null if the user went back.
class SendFilesPage extends StatefulWidget {
  const SendFilesPage({super.key, required this.files, required this.chatName});

  final List<FileToUpload> files;
  final String chatName;

  static Route<String> buildRoute({
    required BuildContext context,
    required List<FileToUpload> files,
    required String chatName,
  }) => MaterialAccountWidgetRoute(context: context, fullscreenDialog: true,
    page: SendFilesPage(files: files, chatName: chatName));

  @override
  State<SendFilesPage> createState() => _SendFilesPageState();
}

class _SendFilesPageState extends State<SendFilesPage> {
  final _caption = TextEditingController();
  int _shown = 0;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Widget _buildFile(FileToUpload file) {
    final type = file.mimeType ?? lookupMimeType(file.filename) ?? '';
    final bytes = file.bytes;
    final card = Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
      Icon(type.startsWith('video/')
          ? Icons.movie_rounded : Icons.insert_drive_file_rounded,
        size: 76, color: Colors.white70),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(file.filename, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, color: Colors.white))),
      Text('${(file.length / (1 << 20)).toStringAsFixed(1)} MB',
        style: const TextStyle(fontSize: 14, color: Colors.white70)),
    ]);
    if (bytes == null || !type.startsWith('image/')) return Center(child: card);
    return InteractiveViewer(
      child: Center(child: Image.memory(bytes, fit: BoxFit.contain,
        errorBuilder: (_, _, _) => card)));
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    const background = Color(0xff0b1418);
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        foregroundColor: Colors.white,
        leading: const CloseButton(),
        title: files.length < 2 ? null : Text('${_shown + 1} of ${files.length}',
          style: const TextStyle(fontSize: 17, color: Colors.white))),
      body: SafeArea(child: Column(children: [
        Expanded(child: PageView(
          onPageChanged: (index) => setState(() => _shown = index),
          children: [for (final file in files) _buildFile(file)])),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: TextField(
              controller: _caption,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 17, color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Add a caption…',
                hintStyle: const TextStyle(color: Colors.white60),
                filled: true,
                fillColor: const Color(0xff1f2f36),
                isDense: true,
                contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                border: OutlineInputBorder(borderSide: BorderSide.none,
                  borderRadius: BorderRadius.circular(25))))),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Send',
              style: IconButton.styleFrom(
                fixedSize: const Size.square(48),
                backgroundColor: kNvBrand, foregroundColor: Colors.white),
              icon: const Icon(Icons.send_rounded, size: 22),
              onPressed: () => Navigator.pop(context, _caption.text.trim())),
          ])),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('To ${widget.chatName}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Colors.white60))),
      ])));
  }
}
