import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../media/presentation/pages/video_player_page.dart';
import '../../pdf/presentation/pages/pdf_viewer_page.dart';
import 'external_audio_player.dart';
import 'pages/document_viewer_page.dart';
import 'pages/epub_viewer_page.dart';
import 'pages/slide_viewer_page.dart';
import 'pages/spreadsheet_viewer_page.dart';
import 'pages/text_viewer_page.dart';

enum AttachmentFormat {
  pdf('pdf'),
  epub('epub'),
  word('doc'),
  wordXml('docx'),
  openDocument('odt'),
  richText('rtf'),
  plainText('txt'),
  spreadsheet(null),
  presentation(null),
  image('img'),
  svg('img'),
  video(null),
  audio(null);

  const AttachmentFormat(this.stagingSuffix);
  final String? stagingSuffix;

  /// Picks the staging extension for a borrowed spreadsheet.
  ///
  /// Strong provider MIME types win over the display name; ambiguous providers
  /// (for example `application/vnd.ms-excel` for CSV or XLS) fall back to the
  /// file's own extension. The staged file is later parsed by extension.
  static String spreadsheetStagingSuffix(String mime, String title) {
    final type = mime.split(';').first.trim().toLowerCase();
    final dot = title.lastIndexOf('.');
    final ext = dot >= 0 ? title.substring(dot + 1).trim().toLowerCase() : '';
    const sheetExtensions = {
      'xlsx',
      'xlsm',
      'xltx',
      'xltm',
      'xls',
      'xlt',
      'ods',
      'ots',
      'csv',
      'tsv',
    };
    bool isSheet(String value) => sheetExtensions.contains(value);
    return switch (type) {
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' =>
        isSheet(ext) && const {'xlsm', 'xltx', 'xltm'}.contains(ext) ? ext : 'xlsx',
      'application/vnd.ms-excel.sheet.macroenabled.12' => 'xlsm',
      'application/vnd.oasis.opendocument.spreadsheet' => ext == 'ots' ? 'ots' : 'ods',
      'application/vnd.ms-excel' => isSheet(ext) ? ext : 'xls',
      'text/csv' || 'text/comma-separated-values' => ext == 'tsv' ? 'tsv' : 'csv',
      'text/tab-separated-values' => 'tsv',
      _ => isSheet(ext) ? ext : 'xlsx',
    };
  }

  /// Picks the staging extension for a borrowed presentation. Strong
  /// provider MIME types win; ambiguous ones (for example
  /// `application/vnd.ms-powerpoint`, which also labels OOXML files) fall
  /// back to the display name's own slide extension. The staged file is
  /// parsed by extension, like spreadsheets.
  static String presentationStagingSuffix(String mime, String title) {
    final type = mime.split(';').first.trim().toLowerCase();
    final dot = title.lastIndexOf('.');
    final ext = dot >= 0 ? title.substring(dot + 1).trim().toLowerCase() : '';
    const slideExtensions = {
      'pptx',
      'pptm',
      'ppsx',
      'ppsm',
      'potx',
      'potm',
      'odp',
      'otp',
      'fodp',
      'ppt',
    };
    bool isSlide(String value) => slideExtensions.contains(value);
    return switch (type) {
      'application/vnd.openxmlformats-officedocument.presentationml.presentation' =>
        isSlide(ext) &&
                const {'pptm', 'ppsx', 'ppsm', 'potx', 'potm'}.contains(ext)
            ? ext
            : 'pptx',
      'application/vnd.openxmlformats-officedocument.presentationml.template' =>
        ext == 'potm' ? 'potm' : 'potx',
      'application/vnd.openxmlformats-officedocument.presentationml.slideshow' =>
        ext == 'ppsm' ? 'ppsm' : 'ppsx',
      'application/vnd.oasis.opendocument.presentation' =>
        ext == 'otp' || ext == 'fodp' ? ext : 'odp',
      'application/vnd.ms-powerpoint' => isSlide(ext) ? ext : 'ppt',
      _ => isSlide(ext) ? ext : 'pptx',
    };
  }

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
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' ||
      'application/vnd.ms-excel.sheet.macroenabled.12' ||
      'application/vnd.ms-excel' ||
      'application/vnd.oasis.opendocument.spreadsheet' ||
      'text/csv' ||
      'text/comma-separated-values' ||
      'text/tab-separated-values' => spreadsheet,
      'application/vnd.openxmlformats-officedocument.presentationml.presentation' ||
      'application/vnd.openxmlformats-officedocument.presentationml.template' ||
      'application/vnd.openxmlformats-officedocument.presentationml.slideshow' ||
      'application/vnd.ms-powerpoint' ||
      'application/vnd.oasis.opendocument.presentation' => presentation,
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
    final suffix = switch (format) {
      AttachmentFormat.spreadsheet => AttachmentFormat.spreadsheetStagingSuffix(
        data['mime'] ?? '',
        data['title'] ?? '',
      ),
      AttachmentFormat.presentation =>
        AttachmentFormat.presentationStagingSuffix(
          data['mime'] ?? '',
          data['title'] ?? '',
        ),
      _ => format.stagingSuffix,
    };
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
      AttachmentFormat.spreadsheet => SpreadsheetViewerPage(
        filePath: path!,
        title: title,
        onClose: close,
        temporary: true,
      ),
      AttachmentFormat.presentation => SlideViewerPage(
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
