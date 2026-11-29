import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/platform/file_exclusion_filter.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:makaw/features/terminal/domain/model_registry.dart';

/// Multi-source model discovery service supporting Ollama, Hugging Face, local files, and more.
class ModelDiscoveryService {
  ModelDiscoveryService({
    http.Client? httpClient,
    Duration? timeout,
    this.searchDirectories,
  }) : _client = httpClient ?? http.Client(),
       _timeout = timeout ?? const Duration(seconds: 30);

  final List<String>? searchDirectories;
  final http.Client _client;
  final Duration _timeout;

  // Ollama default endpoint
  static const String _defaultOllamaHost = 'http://127.0.0.1:11434';

  // Hugging Face API
  static const String _hfApiBase = 'https://huggingface.co/api';
  static const String _hfSearchEndpoint = '$_hfApiBase/models';

  /// Discovers models from all configured sources.
  Future<ModelDiscoveryResult> discover(ModelDiscoveryQuery query) async {
    final futures = <Future<List<ModelEntry>>>[];

    final sources = query.sources ?? ModelSource.values;

    if (sources.contains(ModelSource.ollama)) {
      futures.add(_discoverOllama(query));
    }
    if (sources.contains(ModelSource.huggingFace)) {
      futures.add(_discoverHuggingFace(query));
    }
    if (sources.contains(ModelSource.localFile)) {
      futures.add(_discoverLocalFiles(query));
    }
    if (sources.contains(ModelSource.llamaCpp)) {
      futures.add(_discoverLlamaCppModels(query));
    }
    if (sources.contains(ModelSource.vllm)) {
      futures.add(_discoverVllmEndpoints(query));
    }
    if (sources.contains(ModelSource.tgi)) {
      futures.add(_discoverTgiEndpoints(query));
    }

    final allResults = await Future.wait(futures);
    var allModels =
        {
          for (final entry in allResults.expand((e) => e)) entry.id: entry,
        }.values.toList();

    // Apply filters
    allModels = _applyFilters(allModels, query);

    // Sort by relevance (installed first, then by name)
    allModels.sort((a, b) {
      final aInstalled =
          a.installStatus == ModelInstallStatus.installed ? 0 : 1;
      final bInstalled =
          b.installStatus == ModelInstallStatus.installed ? 0 : 1;
      if (aInstalled != bInstalled) return aInstalled - bInstalled;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    // Paginate
    final offset = query.offset;
    final limit = query.limit;
    final paginated = allModels.skip(offset).take(limit).toList();

    return ModelDiscoveryResult(
      models: paginated,
      totalCount: allModels.length,
      offset: offset,
      limit: limit,
      hasMore: offset + limit < allModels.length,
      countsBySource: _countBySource(allModels),
      countsByFormat: _countByFormat(allModels),
    );
  }

  /// Discovers locally running Ollama models.
  Future<List<ModelEntry>> _discoverOllama(ModelDiscoveryQuery query) async {
    final models = <ModelEntry>[];
    String ollamaHost = _defaultOllamaHost;

    // Try to get from env or preferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final customHost = prefs.getString('ollama_host');
      if (customHost != null && customHost.isNotEmpty) {
        ollamaHost = customHost;
      }
    } catch (_) {}

    try {
      final response = await _client
          .get(Uri.parse('$ollamaHost/api/tags'))
          .timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final ollamaModels = (data['models'] as List<dynamic>? ?? []);

        for (final m in ollamaModels) {
          final name = m['name'] as String? ?? '';
          final size = (m['size'] as int?) ?? 0;
          final digest = m['digest'] as String? ?? '';
          final modifiedAt = m['modified_at'] as String? ?? '';
          final details = m['details'] as Map<String, dynamic>? ?? {};

          final family = details['family'] as String? ?? '';
          final paramSize = details['parameter_size'] as String? ?? '';
          final quantization = details['quantization_level'] as String? ?? '';

          // Parse capabilities from family/name
          final capabilities = _inferCapabilitiesFromName(name, family);

          models.add(
            ModelEntry(
              id: 'ollama:$name',
              name: name,
              source: ModelSource.ollama,
              format: ModelFormat.gguf,
              version: name.contains(':') ? name.split(':').last : 'latest',
              sizeHuman: _formatBytes(size),
              sizeBytes: size,
              capabilities: capabilities,
              description:
                  'Ollama model: $family${paramSize.isNotEmpty ? " ($paramSize)" : ""}',
              modelFamily: family,
              ollamaTag: name,
              quantization: _parseQuantization(quantization),
              contextLength: _inferContextLength(family, paramSize),
              license: _inferLicense(family),
              installStatus: ModelInstallStatus.installed,
              installPath: 'ollama://$name',
              installedAt: _parseDateTime(modifiedAt),
              discoveredAt: DateTime.now(),
              metadata: {'digest': digest, 'details': details},
            ),
          );
        }
      }
    } catch (e) {
      // Ollama not running or unreachable - return empty
    }

    return models;
  }

  /// Discovers models from Hugging Face Hub.
  Future<List<ModelEntry>> _discoverHuggingFace(
    ModelDiscoveryQuery query,
  ) async {
    final models = <ModelEntry>[];

    try {
      // Build search query
      final params = <String, String>{
        'limit': '50',
        'sort': 'downloads',
        'direction': '-1',
        'filter': 'gguf',
        'full': 'true',
      };

      final search = query.searchText?.trim();
      if (search != null && search.isNotEmpty) params['search'] = search;

      final uri = Uri.parse(_hfSearchEndpoint).replace(queryParameters: params);
      final response = await _client.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final List<dynamic> results = jsonDecode(response.body);

        for (final m in results.take(50)) {
          final modelId = (m['id'] ?? m['modelId']) as String? ?? '';
          final revision = m['sha'] as String? ?? '';
          if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(revision) ||
              !RegExp(
                r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*$',
              ).hasMatch(modelId)) {
            continue;
          }
          final author = modelId.split('/').first;
          final name = modelId.split('/').last;
          final downloads = (m['downloads'] as int?) ?? 0;
          final likes = (m['likes'] as int?) ?? 0;
          final tags = (m['tags'] as List<dynamic>? ?? []).cast<String>();
          final pipelineTag = m['pipeline_tag'] as String? ?? '';
          final libraryName = m['library_name'] as String? ?? '';

          final capabilities = _inferCapabilitiesFromTags(tags, pipelineTag);
          for (final file
              in (m['siblings'] as List? ?? const []).whereType<Map>()) {
            final filename = file['rfilename'] as String? ?? '';
            // First slice: single-file GGUFs only; never offer a shard as a full model.
            if (!RegExp(
                  r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.gguf$',
                  caseSensitive: false,
                ).hasMatch(filename) ||
                RegExp(
                  r'-\d+-of-\d+\.gguf$',
                  caseSensitive: false,
                ).hasMatch(filename)) {
              continue;
            }
            final size = (file['size'] as int?) ?? 0;
            models.add(
              ModelEntry(
                id: 'hf:$modelId@$revision/$filename',
                name: '$name / $filename',
                source: ModelSource.huggingFace,
                format: ModelFormat.gguf,
                version: revision,
                sizeBytes: size,
                sizeHuman: size == 0 ? 'Size unknown' : _formatBytes(size),
                capabilities: capabilities,
                description: '$modelId (${_formatCount(downloads)} downloads)',
                modelFamily: _extractFamily(name),
                author: author,
                repoId: modelId,
                ggufFileName: filename,
                quantization: _inferQuantizationFromFilename(filename),
                contextLength: _inferContextLengthFromTags(tags),
                license: _inferLicenseFromTags(tags),
                homepageUrl: 'https://huggingface.co/$modelId',
                sha256: file['lfs']?['sha256'] as String?,
                discoveredAt: DateTime.now(),
                metadata: {'likes': likes, 'libraryName': libraryName},
              ),
            );
          }
        }
      }
    } catch (e) {
      // Network error or API change - return empty
    }

    return models;
  }

  /// Discovers local GGUF/model files in common directories.
  Future<List<ModelEntry>> _discoverLocalFiles(
    ModelDiscoveryQuery query,
  ) async {
    final models = <ModelEntry>[];
    final searchDirs = searchDirectories ?? _getModelSearchDirectories();

    for (final dir in searchDirs) {
      try {
        final directory = Directory(dir);
        if (!await directory.exists()) continue;

        await for (final entity in _safeFiles(directory)) {
          final ext = p.extension(entity.path).toLowerCase();
          if (_isModelFileExtension(ext)) {
            final stat = await entity.stat();
            final name = p.basenameWithoutExtension(entity.path);
            final format = _inferFormatFromExtension(ext);
            final quantization = _inferQuantizationFromFilename(name);
            final sizeBytes = stat.size;

            models.add(
              ModelEntry(
                id: 'local:${entity.path}',
                name: name,
                source: ModelSource.localFile,
                format: format,
                version: 'local',
                sizeHuman: _formatBytes(sizeBytes),
                sizeBytes: sizeBytes,
                capabilities: _inferCapabilitiesFromName(name, ''),
                description: 'Local model file: ${entity.path}',
                ggufFileName: p.basename(entity.path),
                quantization: quantization,
                sourcePath: entity.path,
                discoveredAt: DateTime.now(),
                metadata: {'fullPath': entity.path, 'extension': ext},
              ),
            );
          }
        }
      } catch (e) {
        // Skip inaccessible directories
      }
    }

    return models;
  }

  // Directory.list(recursive: true) cannot prune a private subtree before reading it.
  Stream<File> _safeFiles(Directory root) async* {
    if (FileExclusionFilter.isSystemDirectory(root.path) ||
        FileExclusionFilter.shouldExclude(root.path) ||
        await FileSystemEntity.type(root.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      return;
    }
    try {
      await for (final item in root.list(followLinks: false)) {
        if (FileExclusionFilter.shouldExclude(item.path)) continue;
        if (item is Directory) {
          yield* _safeFiles(item);
        } else if (item is File) {
          yield item;
        }
      }
    } on FileSystemException {
      /* Inaccessible directories are not catalog entries. */
    }
  }

  /// Discovers llama.cpp compatible models (GGUF) from known repos.
  Future<List<ModelEntry>> _discoverLlamaCppModels(
    ModelDiscoveryQuery query,
  ) async {
    // This would fetch from known llama.cpp model registries
    // For now, return empty - can be extended with llama.cpp model index
    return [];
  }

  /// Discovers vLLM compatible endpoints.
  Future<List<ModelEntry>> _discoverVllmEndpoints(
    ModelDiscoveryQuery query,
  ) async {
    // Check for local vLLM server
    return [];
  }

  /// Discovers TGI compatible endpoints.
  Future<List<ModelEntry>> _discoverTgiEndpoints(
    ModelDiscoveryQuery query,
  ) async {
    // Check for local TGI server
    return [];
  }

  List<ModelEntry> _applyFilters(
    List<ModelEntry> models,
    ModelDiscoveryQuery query,
  ) {
    var filtered =
        models.where((m) => m.matchesSearch(query.searchText)).toList();

    if (query.formats != null && query.formats!.isNotEmpty) {
      filtered =
          filtered.where((m) => query.formats!.contains(m.format)).toList();
    }

    if (query.capabilities != null && query.capabilities!.isNotEmpty) {
      filtered =
          filtered
              .where(
                (m) =>
                    query.capabilities!.any((c) => m.capabilities.contains(c)),
              )
              .toList();
    }

    if (query.modelFamilies != null && query.modelFamilies!.isNotEmpty) {
      filtered =
          filtered
              .where(
                (m) =>
                    m.modelFamily != null &&
                    query.modelFamilies!.contains(m.modelFamily),
              )
              .toList();
    }

    if (query.minQuantization != null) {
      final minIndex = QuantizationLevel.values.indexOf(query.minQuantization!);
      filtered =
          filtered
              .where(
                (m) =>
                    m.quantization != null &&
                    QuantizationLevel.values.indexOf(m.quantization!) >=
                        minIndex,
              )
              .toList();
    }

    if (query.maxSizeBytes != null) {
      filtered =
          filtered.where((m) => m.sizeBytes <= query.maxSizeBytes!).toList();
    }

    if (query.contextLengthMin != null && query.contextLengthMin!.isNotEmpty) {
      filtered =
          filtered
              .where(
                (m) =>
                    m.contextLength != null &&
                    _compareContextLength(
                          m.contextLength!,
                          query.contextLengthMin!,
                        ) >=
                        0,
              )
              .toList();
    }

    if (query.onlyInstalled == true) {
      filtered =
          filtered
              .where((m) => m.installStatus == ModelInstallStatus.installed)
              .toList();
    }

    if (query.onlyLocal == true) {
      filtered =
          filtered
              .where(
                (m) =>
                    m.source == ModelSource.localFile ||
                    m.source == ModelSource.ollama,
              )
              .toList();
    }

    return filtered;
  }

  Map<ModelSource, int> _countBySource(List<ModelEntry> models) {
    final counts = <ModelSource, int>{};
    for (final m in models) {
      counts[m.source] = (counts[m.source] ?? 0) + 1;
    }
    return counts;
  }

  Map<ModelFormat, int> _countByFormat(List<ModelEntry> models) {
    final counts = <ModelFormat, int>{};
    for (final m in models) {
      counts[m.format] = (counts[m.format] ?? 0) + 1;
    }
    return counts;
  }

  // Helper methods
  List<ModelCapability> _inferCapabilitiesFromName(String name, String family) {
    final lower = '${name.toLowerCase()} ${family.toLowerCase()}';
    final caps = <ModelCapability>[];

    if (lower.contains('code') || lower.contains('coder')) {
      caps.add(ModelCapability.code);
    }
    if (lower.contains('instruct') || lower.contains('chat')) {
      caps.add(ModelCapability.chat);
    }
    if (lower.contains('reason') ||
        lower.contains('cot') ||
        lower.contains('o1')) {
      caps.add(ModelCapability.reasoning);
    }
    if (lower.contains('embed')) caps.add(ModelCapability.embedding);
    if (lower.contains('vision') ||
        lower.contains('llava') ||
        lower.contains('multimodal')) {
      caps.add(ModelCapability.vision);
    }
    if (lower.contains('audio') ||
        lower.contains('whisper') ||
        lower.contains('tts')) {
      caps.add(ModelCapability.audio);
    }
    if (lower.contains('tool') || lower.contains('function')) {
      caps.add(ModelCapability.toolUse);
    }
    if (lower.contains('json')) caps.add(ModelCapability.jsonMode);

    if (caps.isEmpty) caps.add(ModelCapability.chat);
    caps.add(ModelCapability.streaming);

    return caps;
  }

  List<ModelCapability> _inferCapabilitiesFromTags(
    List<String> tags,
    String pipelineTag,
  ) {
    final caps = <ModelCapability>[];
    final allTags = [...tags, pipelineTag].join(' ').toLowerCase();

    if (allTags.contains('text-generation') ||
        allTags.contains('conversational')) {
      caps.add(ModelCapability.chat);
    }
    if (allTags.contains('code') || allTags.contains('code-generation')) {
      caps.add(ModelCapability.code);
    }
    if (allTags.contains('reasoning') || allTags.contains('chain-of-thought')) {
      caps.add(ModelCapability.reasoning);
    }
    if (allTags.contains('feature-extraction') ||
        allTags.contains('embedding')) {
      caps.add(ModelCapability.embedding);
    }
    if (allTags.contains('image-to-text') ||
        allTags.contains('visual-question-answering')) {
      caps.add(ModelCapability.vision);
    }
    if (allTags.contains('audio') ||
        allTags.contains('automatic-speech-recognition') ||
        allTags.contains('text-to-speech')) {
      caps.add(ModelCapability.audio);
    }
    if (allTags.contains('tool-use') || allTags.contains('function-calling')) {
      caps.add(ModelCapability.toolUse);
    }

    if (caps.isEmpty) caps.add(ModelCapability.chat);
    caps.add(ModelCapability.streaming);

    return caps;
  }

  ModelFormat _inferFormatFromExtension(String ext) {
    switch (ext) {
      case '.gguf':
        return ModelFormat.gguf;
      case '.safetensors':
        return ModelFormat.safetensors;
      case '.bin':
      case '.pt':
      case '.pth':
        return ModelFormat.pytorch;
      case '.onnx':
        return ModelFormat.onnx;
      case '.mlx':
        return ModelFormat.mlx;
      case '.exe':
        return ModelFormat.exe;
      default:
        return ModelFormat.unknown;
    }
  }

  QuantizationLevel? _inferQuantizationFromFilename(String filename) {
    final lower = filename.toLowerCase();
    if (lower.contains('q2_k') || lower.contains('q2k')) {
      return QuantizationLevel.q2K;
    }
    if (lower.contains('q3_k') || lower.contains('q3k')) {
      return QuantizationLevel.q3K;
    }
    if (lower.contains('q4_k') ||
        lower.contains('q4k') ||
        lower.contains('q4_0') ||
        lower.contains('q4_1')) {
      return QuantizationLevel.q4K;
    }
    if (lower.contains('q5_k') ||
        lower.contains('q5k') ||
        lower.contains('q5_0') ||
        lower.contains('q5_1')) {
      return QuantizationLevel.q5K;
    }
    if (lower.contains('q6_k') || lower.contains('q6k')) {
      return QuantizationLevel.q6K;
    }
    if (lower.contains('q8_k') ||
        lower.contains('q8k') ||
        lower.contains('q8_0')) {
      return QuantizationLevel.q8K;
    }
    if (lower.contains('f16') || lower.contains('fp16')) {
      return QuantizationLevel.f16;
    }
    if (lower.contains('f32') || lower.contains('fp32')) {
      return QuantizationLevel.f32;
    }
    return null;
  }

  QuantizationLevel? _parseQuantization(String q) {
    final lower = q.toLowerCase();
    if (lower.contains('q2')) return QuantizationLevel.q2K;
    if (lower.contains('q3')) return QuantizationLevel.q3K;
    if (lower.contains('q4')) return QuantizationLevel.q4K;
    if (lower.contains('q5')) return QuantizationLevel.q5K;
    if (lower.contains('q6')) return QuantizationLevel.q6K;
    if (lower.contains('q8')) return QuantizationLevel.q8K;
    if (lower.contains('f16')) return QuantizationLevel.f16;
    if (lower.contains('f32')) return QuantizationLevel.f32;
    return null;
  }

  String? _inferContextLength(String family, String paramSize) {
    final lower = '$family $paramSize'.toLowerCase();
    if (lower.contains('128k')) return '128k';
    if (lower.contains('32k')) return '32k';
    if (lower.contains('16k')) return '16k';
    if (lower.contains('8k')) return '8k';
    if (lower.contains('4k')) return '4k';
    // Defaults by family
    if (lower.contains('llama3') || lower.contains('llama-3')) return '8k';
    if (lower.contains('qwen2.5') || lower.contains('qwen2')) return '32k';
    if (lower.contains('mistral')) return '32k';
    if (lower.contains('gemma')) return '8k';
    if (lower.contains('phi3') || lower.contains('phi-3')) return '128k';
    return '4k';
  }

  String? _inferContextLengthFromTags(List<String> tags) {
    final tagStr = tags.join(' ').toLowerCase();
    if (tagStr.contains('128k') || tagStr.contains('131072')) return '128k';
    if (tagStr.contains('32k') || tagStr.contains('32768')) return '32k';
    if (tagStr.contains('16k') || tagStr.contains('16384')) return '16k';
    if (tagStr.contains('8k') || tagStr.contains('8192')) return '8k';
    if (tagStr.contains('4k') || tagStr.contains('4096')) return '4k';
    return null;
  }

  String _inferLicense(String family) {
    final lower = family.toLowerCase();
    if (lower.contains('llama')) return 'Llama Community License';
    if (lower.contains('mistral')) return 'Apache-2.0';
    if (lower.contains('qwen')) return 'Tongyi Qianwen License';
    if (lower.contains('gemma')) return 'Gemma License';
    if (lower.contains('phi')) return 'MIT';
    return 'Unknown';
  }

  String _inferLicenseFromTags(List<String> tags) {
    final tagStr = tags.join(' ').toLowerCase();
    if (tagStr.contains('apache')) return 'Apache-2.0';
    if (tagStr.contains('mit')) return 'MIT';
    if (tagStr.contains('bsd')) return 'BSD';
    if (tagStr.contains('gpl')) return 'GPL';
    if (tagStr.contains('llama')) return 'Llama Community License';
    return 'Unknown';
  }

  String _extractFamily(String name) {
    // Extract model family from name (e.g., "Qwen2.5-Coder-7B-Instruct" -> "qwen2.5")
    final lower = name.toLowerCase();
    if (lower.contains('qwen2.5')) return 'qwen2.5';
    if (lower.contains('qwen2')) return 'qwen2';
    if (lower.contains('qwen')) return 'qwen';
    if (lower.contains('llama3.1') || lower.contains('llama-3.1')) {
      return 'llama3.1';
    }
    if (lower.contains('llama3') || lower.contains('llama-3')) return 'llama3';
    if (lower.contains('llama2') || lower.contains('llama-2')) return 'llama2';
    if (lower.contains('mistral')) return 'mistral';
    if (lower.contains('gemma2') || lower.contains('gemma-2')) return 'gemma2';
    if (lower.contains('gemma')) return 'gemma';
    if (lower.contains('phi3') || lower.contains('phi-3')) return 'phi3';
    if (lower.contains('phi')) return 'phi';
    if (lower.contains('yi')) return 'yi';
    if (lower.contains('deepseek')) return 'deepseek';
    if (lower.contains('codellama')) return 'codellama';
    if (lower.contains('starcoder')) return 'starcoder';
    // Try to extract first word before dash/number
    final match = RegExp(r'^([a-z]+)').firstMatch(lower);
    return match?.group(1) ?? 'unknown';
  }

  bool _isModelFileExtension(String ext) {
    return [
      '.gguf',
      '.safetensors',
      '.bin',
      '.pt',
      '.pth',
      '.onnx',
      '.mlx',
    ].contains(ext);
  }

  List<String> _getModelSearchDirectories() {
    if (Platform.isAndroid) return ['/storage/emulated/0/Download'];
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    return [
      if (home != null) ...[
        p.join(home, 'models'),
        p.join(home, 'Downloads'),
        p.join(home, 'Documents', 'models'),
      ],
    ];
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _formatCount(int count) {
    if (count < 1000) return '$count';
    if (count < 1_000_000) return '${(count / 1000).toStringAsFixed(1)}k';
    return '${(count / 1_000_000).toStringAsFixed(1)}M';
  }

  DateTime? _parseDateTime(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      return DateTime.parse(s);
    } catch (_) {
      return null;
    }
  }

  int _compareContextLength(String a, String b) {
    // Compare context lengths like "32k" vs "128k"
    final aNum = int.tryParse(a.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final bNum = int.tryParse(b.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final aMult =
        a.toLowerCase().contains('m')
            ? 1_000_000
            : (a.toLowerCase().contains('k') ? 1_000 : 1);
    final bMult =
        b.toLowerCase().contains('m')
            ? 1_000_000
            : (b.toLowerCase().contains('k') ? 1_000 : 1);
    return (aNum * aMult).compareTo(bNum * bMult);
  }

  void dispose() {
    _client.close();
  }
}
