/// Source registry for model discovery.
enum ModelSource {
  ollama('Ollama Local'),
  huggingFace('Hugging Face'),
  llamaCpp('llama.cpp / GGUF'),
  localFile('Local File / Directory'),
  vllm('vLLM / OpenAI Compatible'),
  tgi('TGI / Hugging Face Inference'),
  custom('Custom Endpoint');

  const ModelSource(this.displayName);
  final String displayName;
}

/// Model format / runtime type.
enum ModelFormat {
  gguf('GGUF (llama.cpp)'),
  safetensors('SafeTensors (HF)'),
  pytorch('PyTorch Bin'),
  onnx('ONNX'),
  mlx('MLX (Apple Silicon)'),
  exe('Executable Binary'),
  docker('Docker Image'),
  unknown('Unknown');

  const ModelFormat(this.displayName);
  final String displayName;
}

/// Quantization level for GGUF models.
enum QuantizationLevel {
  q2K('Q2_K'),
  q3K('Q3_K'),
  q4K('Q4_K'),
  q5K('Q5_K'),
  q6K('Q6_K'),
  q8K('Q8_K'),
  f16('F16'),
  f32('F32'),
  unknown('Unknown');

  const QuantizationLevel(this.label);
  final String label;
}

/// Model capability tags.
enum ModelCapability {
  chat('Chat / Instruct'),
  code('Code Generation'),
  reasoning('Reasoning / CoT'),
  embedding('Embeddings'),
  vision('Vision / Multimodal'),
  audio('Audio / Speech'),
  toolUse('Tool Use / Function Calling'),
  jsonMode('JSON Mode'),
  streaming('Streaming'),
  speculative('Speculative Decoding');

  const ModelCapability(this.displayName);
  final String displayName;
}

/// Installation status of a model.
enum ModelInstallStatus {
  notInstalled('Not Installed'),
  downloading('Downloading'),
  verifying('Verifying'),
  installing('Installing'),
  installed('Installed'),
  failed('Failed'),
  updating('Updating');

  const ModelInstallStatus(this.displayName);
  final String displayName;
}

/// A discovered or installed AI model entry.
class ModelEntry {
  const ModelEntry({
    required this.id,
    required this.name,
    required this.source,
    required this.format,
    required this.version,
    required this.sizeHuman,
    required this.sizeBytes,
    required this.capabilities,
    required this.description,
    this.modelFamily,
    this.author,
    this.repoId,
    this.ollamaTag,
    this.ggufFileName,
    this.quantization,
    this.contextLength,
    this.license,
    this.homepageUrl,
    this.downloadUrl,
    this.sha256,
    this.installStatus = ModelInstallStatus.notInstalled,
    this.installPath,
    this.installedAt,
    this.lastUsedAt,
    this.useCount = 0,
    this.runtimeConfig,
    this.discoveredAt,
    this.metadata,
    this.sourcePath,
    this.managedSha256,
  });
  final String id;
  final String name;
  final ModelSource source;
  final ModelFormat format;
  final String version;
  final String sizeHuman;
  final int sizeBytes;
  final List<ModelCapability> capabilities;
  final String description;
  final String? modelFamily;
  final String? author;
  final String? repoId;
  final String? ollamaTag;
  final String? ggufFileName;
  final QuantizationLevel? quantization;
  final String? contextLength;
  final String? license;
  final String? homepageUrl;
  final String? downloadUrl;
  final String? sha256;
  final ModelInstallStatus installStatus;
  final String? installPath;
  final DateTime? installedAt;
  final DateTime? lastUsedAt;
  final int useCount;
  final Map<String, dynamic>? runtimeConfig;
  final DateTime? discoveredAt;
  final Map<String, dynamic>? metadata;
  final String? sourcePath;
  final String? managedSha256;

  /// Shared by discovery (before paging) and the registry list (no network).
  bool matchesSearch(String? query) {
    final term = query?.trim().toLowerCase();
    if (term == null || term.isEmpty) return true;
    return [
      name,
      id,
      description,
      modelFamily,
      author,
    ].any((field) => field?.toLowerCase().contains(term) ?? false);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source.name,
    'format': format.name,
    'version': version,
    'sizeHuman': sizeHuman,
    'sizeBytes': sizeBytes,
    'capabilities': capabilities.map((v) => v.name).toList(),
    'description': description,
    'modelFamily': modelFamily,
    'author': author,
    'repoId': repoId,
    'ollamaTag': ollamaTag,
    'ggufFileName': ggufFileName,
    'quantization': quantization?.name,
    'contextLength': contextLength,
    'license': license,
    'homepageUrl': homepageUrl,
    'downloadUrl': downloadUrl,
    'sha256': sha256,
    'installStatus': installStatus.name,
    'installPath': installPath,
    'installedAt': installedAt?.toIso8601String(),
    'lastUsedAt': lastUsedAt?.toIso8601String(),
    'useCount': useCount,
    'runtimeConfig': runtimeConfig,
    'discoveredAt': discoveredAt?.toIso8601String(),
    'metadata': metadata,
    'sourcePath': sourcePath,
    'managedSha256': managedSha256,
  };

  factory ModelEntry.fromJson(Map<String, dynamic> json) => ModelEntry(
    id: json['id'] as String,
    name: json['name'] as String,
    source: ModelSource.values.byName(json['source'] as String),
    format: ModelFormat.values.byName(json['format'] as String),
    version: json['version'] as String,
    sizeHuman: json['sizeHuman'] as String,
    sizeBytes: json['sizeBytes'] as int,
    capabilities:
        (json['capabilities'] as List)
            .cast<String>()
            .map(ModelCapability.values.byName)
            .toList(),
    description: json['description'] as String,
    modelFamily: json['modelFamily'] as String?,
    author: json['author'] as String?,
    repoId: json['repoId'] as String?,
    ollamaTag: json['ollamaTag'] as String?,
    ggufFileName: json['ggufFileName'] as String?,
    quantization:
        json['quantization'] == null
            ? null
            : QuantizationLevel.values.byName(json['quantization'] as String),
    contextLength: json['contextLength'] as String?,
    license: json['license'] as String?,
    homepageUrl: json['homepageUrl'] as String?,
    downloadUrl: json['downloadUrl'] as String?,
    sha256: json['sha256'] as String?,
    installStatus:
        json['installStatus'] == null
            ? ModelInstallStatus.notInstalled
            : ModelInstallStatus.values.byName(json['installStatus'] as String),
    installPath: json['installPath'] as String?,
    installedAt:
        json['installedAt'] == null
            ? null
            : DateTime.parse(json['installedAt'] as String),
    lastUsedAt:
        json['lastUsedAt'] == null
            ? null
            : DateTime.parse(json['lastUsedAt'] as String),
    useCount: (json['useCount'] as int?) ?? 0,
    runtimeConfig: json['runtimeConfig'] as Map<String, dynamic>?,
    discoveredAt:
        json['discoveredAt'] == null
            ? null
            : DateTime.parse(json['discoveredAt'] as String),
    metadata: json['metadata'] as Map<String, dynamic>?,
    sourcePath: json['sourcePath'] as String?,
    managedSha256: json['managedSha256'] as String?,
  );

  ModelEntry copyWith({
    ModelInstallStatus? installStatus,
    String? installPath,
    DateTime? installedAt,
    DateTime? lastUsedAt,
    int? useCount,
    Map<String, dynamic>? metadata,
    String? managedSha256,
    bool clearInstallation = false,
  }) => ModelEntry(
    id: id,
    name: name,
    source: source,
    format: format,
    version: version,
    sizeHuman: sizeHuman,
    sizeBytes: sizeBytes,
    capabilities: capabilities,
    description: description,
    modelFamily: modelFamily,
    author: author,
    repoId: repoId,
    ollamaTag: ollamaTag,
    ggufFileName: ggufFileName,
    quantization: quantization,
    contextLength: contextLength,
    license: license,
    homepageUrl: homepageUrl,
    downloadUrl: downloadUrl,
    sha256: sha256,
    installStatus: installStatus ?? this.installStatus,
    installPath: clearInstallation ? null : installPath ?? this.installPath,
    installedAt: clearInstallation ? null : installedAt ?? this.installedAt,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    useCount: useCount ?? this.useCount,
    runtimeConfig: runtimeConfig,
    discoveredAt: discoveredAt,
    metadata: metadata ?? this.metadata,
    sourcePath: sourcePath,
    managedSha256:
        clearInstallation ? null : managedSha256 ?? this.managedSha256,
  );
}

/// A configured model instance ready to run (installed + runtime config).
class ModelInstance {
  const ModelInstance({
    required this.id,
    required this.modelEntryId,
    required this.name,
    required this.format,
    required this.executablePath,
    required this.runtimeConfig,
    required this.capabilities,
    this.systemPrompt,
    this.envVars,
    this.autoStart = true,
    this.preferredPort = 0,
    this.createdAt,
    this.lastStartedAt,
    this.startCount = 0,
    this.healthCheckUrl,
  });
  final String id;
  final String modelEntryId;
  final String name;
  final ModelFormat format;
  final String executablePath;
  final Map<String, dynamic> runtimeConfig;
  final List<ModelCapability> capabilities;
  final String? systemPrompt;
  final Map<String, String>? envVars;
  final bool autoStart;
  final int preferredPort;
  final DateTime? createdAt;
  final DateTime? lastStartedAt;
  final int startCount;
  final String? healthCheckUrl;

  Map<String, dynamic> toJson() => {
    'id': id,
    'modelEntryId': modelEntryId,
    'name': name,
    'format': format.name,
    'executablePath': executablePath,
    'runtimeConfig': runtimeConfig,
    'capabilities': capabilities.map((v) => v.name).toList(),
    'systemPrompt': systemPrompt,
    'envVars': envVars,
    'autoStart': autoStart,
    'preferredPort': preferredPort,
    'createdAt': createdAt?.toIso8601String(),
    'lastStartedAt': lastStartedAt?.toIso8601String(),
    'startCount': startCount,
    'healthCheckUrl': healthCheckUrl,
  };

  factory ModelInstance.fromJson(Map<String, dynamic> json) => ModelInstance(
    id: json['id'] as String,
    modelEntryId: json['modelEntryId'] as String,
    name: json['name'] as String,
    format: ModelFormat.values.byName(json['format'] as String),
    executablePath: json['executablePath'] as String,
    runtimeConfig: json['runtimeConfig'] as Map<String, dynamic>,
    capabilities:
        (json['capabilities'] as List)
            .cast<String>()
            .map(ModelCapability.values.byName)
            .toList(),
    systemPrompt: json['systemPrompt'] as String?,
    envVars: (json['envVars'] as Map?)?.cast<String, String>(),
    autoStart: (json['autoStart'] as bool?) ?? true,
    preferredPort: (json['preferredPort'] as int?) ?? 0,
    createdAt:
        json['createdAt'] == null
            ? null
            : DateTime.parse(json['createdAt'] as String),
    lastStartedAt:
        json['lastStartedAt'] == null
            ? null
            : DateTime.parse(json['lastStartedAt'] as String),
    startCount: (json['startCount'] as int?) ?? 0,
    healthCheckUrl: json['healthCheckUrl'] as String?,
  );

  ModelInstance copyWith({
    Map<String, dynamic>? runtimeConfig,
    DateTime? lastStartedAt,
    int? startCount,
  }) => ModelInstance(
    id: id,
    modelEntryId: modelEntryId,
    name: name,
    format: format,
    executablePath: executablePath,
    runtimeConfig: runtimeConfig ?? this.runtimeConfig,
    capabilities: capabilities,
    systemPrompt: systemPrompt,
    envVars: envVars,
    autoStart: autoStart,
    preferredPort: preferredPort,
    createdAt: createdAt,
    lastStartedAt: lastStartedAt ?? this.lastStartedAt,
    startCount: startCount ?? this.startCount,
    healthCheckUrl: healthCheckUrl,
  );
}

/// Model search/discovery query parameters.
class ModelDiscoveryQuery {
  const ModelDiscoveryQuery({
    this.searchText,
    this.sources,
    this.formats,
    this.capabilities,
    this.modelFamilies,
    this.minQuantization,
    this.maxSizeBytes,
    this.contextLengthMin,
    this.onlyInstalled,
    this.onlyLocal,
    this.limit = 50,
    this.offset = 0,
  });
  final String? searchText;
  final List<ModelSource>? sources;
  final List<ModelFormat>? formats;
  final List<ModelCapability>? capabilities;
  final List<String>? modelFamilies;
  final QuantizationLevel? minQuantization;
  final int? maxSizeBytes;
  final String? contextLengthMin;
  final bool? onlyInstalled;
  final bool? onlyLocal;
  final int limit;
  final int offset;
}

/// Discovery result with pagination.
class ModelDiscoveryResult {
  const ModelDiscoveryResult({
    required this.models,
    required this.totalCount,
    required this.offset,
    required this.limit,
    required this.hasMore,
    this.countsBySource,
    this.countsByFormat,
  });
  final List<ModelEntry> models;
  final int totalCount;
  final int offset;
  final int limit;
  final bool hasMore;
  final Map<ModelSource, int>? countsBySource;
  final Map<ModelFormat, int>? countsByFormat;
}

/// Installation progress event.
class ModelInstallProgress {
  const ModelInstallProgress({
    required this.modelEntryId,
    required this.status,
    required this.progress,
    required this.message,
    this.bytesDownloaded,
    this.totalBytes,
    this.currentFile,
    this.error,
  });
  final String modelEntryId;
  final ModelInstallStatus status;
  final double progress;
  final String message;
  final int? bytesDownloaded;
  final int? totalBytes;
  final String? currentFile;
  final String? error;
}

/// Repository contract for model registry persistence.
abstract class ModelRegistryRepository {
  Future<List<ModelEntry>> getAllEntries();
  Future<ModelEntry?> getEntry(String id);
  Future<void> upsertEntry(ModelEntry entry);
  Future<void> deleteEntry(String id);
  Future<void> updateInstallStatus(
    String id,
    ModelInstallStatus status, {
    String? installPath,
    String? error,
  });
  Future<void> recordUsage(String id);

  Future<List<ModelInstance>> getAllInstances();
  Future<ModelInstance?> getInstance(String id);
  Future<void> upsertInstance(ModelInstance instance);
  Future<void> deleteInstance(String id);
  Future<void> updateInstanceRuntime(String id, Map<String, dynamic> config);
  Future<void> recordInstanceStart(String id);
}
