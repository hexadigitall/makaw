import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

class PdfMergerPage extends StatefulWidget {
  const PdfMergerPage({super.key});

  @override
  State<PdfMergerPage> createState() => _PdfMergerPageState();
}

class _PdfMergerPageState extends State<PdfMergerPage> {
  final List<_PdfFile> _files = [];

  static const _kDark = Color(0xFF0F0F1A);
  static const _kCard = Color(0xFF1A1A2E);
  static const _kAccent = Color(0xFF818CF8);
  static const _kMuted = Color(0xFF666680);

  Future<void> _addFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      allowMultiple: true,
    );
    if (result != null && result.files.isNotEmpty) {
      setState(() {
        for (final f in result.files) {
          if (f.path != null && !_files.any((x) => x.path == f.path)) {
            _files.add(_PdfFile(
              path: f.path!,
              name: f.name,
              size: f.size,
            ));
          }
        }
      });
    }
  }

  void _removeFile(int index) {
    setState(() => _files.removeAt(index));
  }

  void _reorderFile(int oldIdx, int newIdx) {
    setState(() {
      if (oldIdx < newIdx) newIdx--;
      final item = _files.removeAt(oldIdx);
      _files.insert(newIdx, item);
    });
  }

  void _mergeFiles() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Verified PDF page merging is disabled until lossless PDF object rewriting lands in FA4.',
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes > 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes > 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kDark,
      appBar: AppBar(
        backgroundColor: _kCard,
        title: const Text('Merge PDFs', style: TextStyle(color: Colors.white, fontSize: 16)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Column(
        children: [
          // Honest FA0 containment notice: never claim raw byte concatenation is a valid PDF merge.
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, color: Colors.amber, size: 18),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Verified PDF merging is unavailable right now. Disabled to protect original files from malformed output (scheduled for FA4).',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

          // Header
          Container(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${_files.length} file${_files.length == 1 ? '' : 's'} selected',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _addFiles,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Files'),
                  style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white),
                ),
              ],
            ),
          ),

          // File list
          Expanded(
            child: _files.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.picture_as_pdf, color: _kMuted, size: 48),
                        const SizedBox(height: 12),
                        Text('No PDF files added', style: TextStyle(color: _kMuted)),
                        const SizedBox(height: 8),
                        Text('Tap "Add Files" to select PDFs to merge',
                            style: TextStyle(color: _kMuted, fontSize: 12)),
                      ],
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _files.length,
                    onReorder: _reorderFile,
                    itemBuilder: (_, i) {
                      final file = _files[i];
                      return Card(
                        key: ValueKey(file.path),
                        color: _kCard,
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(color: _kAccent.withOpacity(0.15), borderRadius: BorderRadius.circular(6)),
                            child: Text('${i + 1}', style: const TextStyle(color: _kAccent, fontWeight: FontWeight.bold)),
                          ),
                          title: Text(file.name, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                          subtitle: Text(_formatSize(file.size), style: const TextStyle(color: _kMuted, fontSize: 11)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.close, color: _kMuted, size: 18),
                                onPressed: () => _removeFile(i),
                              ),
                              const Icon(Icons.drag_handle, color: _kMuted, size: 18),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),

          // Merge button (honestly disabled under FA0 until lossless FA4 PDF merger lands)
          if (_files.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _mergeFiles,
                  icon: const Icon(Icons.lock_outline_rounded, size: 18),
                  label: Text('Merge Unavailable (${_files.length} files queued)'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kCard,
                    foregroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PdfFile {
  final String path;
  final String name;
  final int size;
  const _PdfFile({required this.path, required this.name, required this.size});
}
