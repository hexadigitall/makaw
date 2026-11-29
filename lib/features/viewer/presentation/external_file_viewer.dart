import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../media/presentation/pages/video_player_page.dart';
import '../../pdf/presentation/pages/pdf_viewer_page.dart';
import 'external_audio_player.dart';
import 'pages/document_viewer_page.dart';
import 'pages/epub_viewer_page.dart';
import 'pages/text_viewer_page.dart';

enum AttachmentFormat {
  pdf('pdf'),
  epub('epub'),
  word('doc'),
  wordXml('docx'),
  openDocument('odt'),
  richText('rtf'),
  plainText('txt'),
  image('img'),
  svg('img'),
  video(null),
  audio(null);

  const AttachmentFormat(this.stagingSuffix);
  final String? stagingSuffix;

  static AttachmentFormat? forMime(String mime) {
    final type = mime.split(';').first.trim().toLowerCase();
    if (type.startsWith('audio/')) return audio;
    if (type.startsWith('video/')) return video;
    if (type == 'image/svg+xml') return svg;
    if (type.startsWith('image/')) return image;
    return switch (type) {
      'application/pdf' => pdf,
      'application/epub+zip' => epub,
      'application/msword' => word,
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document' =>
        wordXml,
      'application/vnd.oasis.opendocument.text' => openDocument,
      'application/rtf' || 'text/rtf' => richText,
      'text/plain' => plainText,
      _ => null,
    };
  }
}

class _Attachment {
  const _Attachment(this.format, this.title, this.uri, this.path);
  final AttachmentFormat format;
  final String title;
  final Uri uri;
  final String? path;

  static Future<_Attachment> load() async {
    const channel = MethodChannel('com.hexadigitall.makaw/external_file');
    final data = await channel.invokeMapMethod<String, String?>('describe');
    final format = AttachmentFormat.forMime(data?['mime'] ?? '');
    if (format == null) throw const FormatException('Unsupported file type.');
    final uri = Uri.parse(data!['uri']!);
    final suffix = format.stagingSuffix;
    final path =
        suffix == null
            ? null
            : await channel.invokeMethod<String>('stage', {'suffix': suffix});
    if (suffix != null && path == null) throw const FileSystemException();
    return _Attachment(format, data['title'] ?? 'Attachment', uri, path);
  }

  Widget reader() {
    const close = SystemNavigator.pop;
    return switch (format) {
      AttachmentFormat.pdf => MakawPdfViewerPage(
        filePath: path!,
        title: title,
        onClose: close,
        temporary: true,
      ),
      AttachmentFormat.epub => EpubReaderWidget(
        filePath: path!,
        title: title,
        onClose: close,
        temporary: true,
      ),
      AttachmentFormat.plainText => TextViewerPage(
        filePath: path!,
        title: title,
        onClose: close,
        temporary: true,
      ),
      AttachmentFormat.word ||
      AttachmentFormat.wordXml ||
      AttachmentFormat.openDocument ||
      AttachmentFormat.richText => DocumentViewerPage(
        filePath: path!,
        title: title,
        onClose: close,
        temporary: true,
      ),
      AttachmentFormat.video => DirectVideoPlayer(
        attachmentUri: uri,
        title: title,
        onClose: close,
      ),
      AttachmentFormat.audio => ExternalAudioPlayer(
        uri: uri,
        title: title,
        onClose: close,
      ),
      AttachmentFormat.image || AttachmentFormat.svg => Scaffold(
        appBar: AppBar(
          leading: const BackButton(onPressed: close),
          title: Text(title),
        ),
        body: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child:
                format == AttachmentFormat.svg
                    ? SvgPicture.file(
                      File(path!),
                      semanticsLabel: title,
                      errorBuilder:
                          (_, _, _) =>
                              const Text('This image could not be displayed.'),
                    )
                    : Image.file(
                      File(path!),
                      fit: BoxFit.contain,
                      errorBuilder:
                          (_, _, _) =>
                              const Text('This image could not be displayed.'),
                    ),
          ),
        ),
      ),
    };
  }
}

/// The reader itself is the first route. Dialogs and pushed tool routes pop
/// normally; Back at the root bubbles to Android, not to a synthetic Home.
class ExternalFileViewerApp extends StatefulWidget {
  const ExternalFileViewerApp({super.key});
  @override
  State<ExternalFileViewerApp> createState() => _ExternalFileViewerAppState();
}

class _ExternalFileViewerAppState extends State<ExternalFileViewerApp> {
  late final _attachment = _Attachment.load();
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: FutureBuilder<_Attachment>(
      future: _attachment,
      builder: (_, snapshot) {
        if (snapshot.hasData) return snapshot.requireData.reader();
        final error = snapshot.error;
        return Scaffold(
          appBar: AppBar(
            leading: const BackButton(onPressed: SystemNavigator.pop),
            title: const Text('Open attachment'),
          ),
          body: Center(
            child:
                error == null
                    ? const CircularProgressIndicator(
                      semanticsLabel: 'Opening attachment',
                    )
                    : Text(
                      error is FormatException
                          ? error.message
                          : error is PlatformException && error.message != null
                          ? error.message!
                          : 'This attachment could not be opened.',
                      textAlign: TextAlign.center,
                    ),
          ),
        );
      },
    ),
  );
}
