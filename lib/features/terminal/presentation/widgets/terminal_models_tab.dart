import 'package:flutter/material.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../data/model_discovery_service.dart';
import '../../data/model_installer_service.dart';
import '../../data/model_registry_repository.dart';
import '../../domain/model_registry.dart';

class TerminalModelsTab extends StatefulWidget {
  const TerminalModelsTab({super.key, this.repository});
  final ModelRegistryRepository? repository;
  @override
  State<TerminalModelsTab> createState() => _TerminalModelsTabState();
}

class _TerminalModelsTabState extends State<TerminalModelsTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  // Models tab state
  late final ModelRegistryRepository _modelRepo =
      widget.repository ?? ModelRegistryRepositoryImpl();
  final ModelDiscoveryService _discoveryService = ModelDiscoveryService();
  late final ModelInstallerService _installerService = ModelInstallerService(
    onProgress: (_) {
      if (mounted) setState(() {});
    },
  );
  List<ModelEntry> _models = [];
  bool _loadingModels = true;
  String _modelSearchQuery = '';
  ModelSource? _modelSourceFilter;
  ModelFormat? _modelFormatFilter;
  ModelCapability? _modelCapabilityFilter;
  bool _showOnlyInstalled = false;
  ModelDiscoveryResult? _discoveryResult;
  bool _discovering = false;
  String? _discoveryError;
  final _modelSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadModels();
  }

  @override
  void dispose() {
    _modelSearchCtrl.dispose();
    _discoveryService.dispose();
    _installerService.dispose();
    super.dispose();
  }

  Future<void> _loadModels() async {
    if (!mounted) return;
    setState(() => _loadingModels = true);
    try {
      final entries = await _modelRepo.getAllEntries();
      if (!mounted) return;
      setState(() {
        _models = entries;
        _loadingModels = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingModels = false;
        _discoveryError = 'Cannot read model registry: $e';
      });
    }
  }

  Future<void> _discoverModels() async {
    setState(() {
      _discovering = true;
      _discoveryError = null;
    });
    try {
      final query = ModelDiscoveryQuery(
        searchText: _modelSearchQuery.isNotEmpty ? _modelSearchQuery : null,
        sources: _modelSourceFilter != null ? [_modelSourceFilter!] : null,
        formats: _modelFormatFilter != null ? [_modelFormatFilter!] : null,
        capabilities:
            _modelCapabilityFilter != null ? [_modelCapabilityFilter!] : null,
        onlyInstalled: _showOnlyInstalled,
        limit: 50,
        offset: 0,
      );
      final result = await _discoveryService.discover(query);
      if (!mounted) return;
      setState(() {
        _discoveryResult = result;
        _discovering = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _discovering = false;
        _discoveryError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Combine registry models with discovery results
    final allModels = <ModelEntry>[];
    allModels.addAll(_models);
    if (_discoveryResult != null) {
      for (final m in _discoveryResult!.models) {
        if (!allModels.any((e) => e.id == m.id)) {
          allModels.add(m);
        }
      }
    }

    // Apply filters
    var filtered =
        allModels.where((m) {
          if (_showOnlyInstalled &&
              m.installStatus != ModelInstallStatus.installed) {
            return false;
          }
          if (_modelSourceFilter != null && m.source != _modelSourceFilter) {
            return false;
          }
          if (_modelFormatFilter != null && m.format != _modelFormatFilter) {
            return false;
          }
          if (_modelCapabilityFilter != null &&
              !m.capabilities.contains(_modelCapabilityFilter)) {
            return false;
          }
          return m.matchesSearch(_modelSearchQuery);
        }).toList();

    // Sort: installed first, then by name
    filtered.sort((a, b) {
      final aInstalled = a.installStatus == ModelInstallStatus.installed;
      final bInstalled = b.installStatus == ModelInstallStatus.installed;
      if (aInstalled != bInstalled) return bInstalled ? 1 : -1;
      return a.name.compareTo(b.name);
    });

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Search & Filter Bar
        Card(
          color: const Color(0xFF1E293B),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _modelSearchCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Search models... (name, family, description)',
                    hintStyle: const TextStyle(
                      color: Colors.white38,
                      fontSize: 12,
                    ),
                    prefixIcon: const Icon(
                      Icons.search,
                      color: Color(0xFF94A3B8),
                      size: 18,
                    ),
                    filled: true,
                    fillColor: const Color(0xFF0F172A),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (v) {
                    setState(() => _modelSearchQuery = v);
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _filter<ModelSource>(
                      'All Sources',
                      _modelSourceFilter,
                      const [
                        ModelSource.localFile,
                        ModelSource.ollama,
                        ModelSource.huggingFace,
                      ],
                      (v) => v.displayName,
                      (v) => setState(() => _modelSourceFilter = v),
                    ),
                    _filter<ModelFormat>(
                      'All Formats',
                      _modelFormatFilter,
                      ModelFormat.values,
                      (v) => v.displayName,
                      (v) => setState(() => _modelFormatFilter = v),
                    ),
                    _filter<ModelCapability>(
                      'All Capabilities',
                      _modelCapabilityFilter,
                      ModelCapability.values,
                      (v) => v.displayName,
                      (v) => setState(() => _modelCapabilityFilter = v),
                    ),
                    // Only installed toggle
                    FilterChip(
                      label: const Text(
                        'Installed Only',
                        style: TextStyle(color: Colors.white, fontSize: 11.5),
                      ),
                      selected: _showOnlyInstalled,
                      onSelected: (v) => setState(() => _showOnlyInstalled = v),
                      selectedColor: const Color(0xFF818CF8),
                      checkmarkColor: Colors.white,
                      backgroundColor: const Color(0xFF1E293B),
                      side: const BorderSide(color: Color(0xFF334155)),
                    ),
                    // Discover button
                    FilledButton.icon(
                      onPressed: _discovering ? null : _discoverModels,
                      icon:
                          _discovering
                              ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                              : const Icon(
                                Icons.cloud_download_outlined,
                                size: 16,
                              ),
                      label: Text(
                        _discovering ? 'Discovering...' : 'Discover Models',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF38BDF8),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_discoveryError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _discoveryError!,
                    style: const TextStyle(
                      color: Color(0xFFF87171),
                      fontSize: 12,
                    ),
                  ),
                ],
                if (_discoveryResult != null && !_discovering) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Found ${_discoveryResult!.totalCount} models (showing ${_discoveryResult!.models.length})',
                    style: const TextStyle(
                      color: Color(0xFF34D399),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Model list
        if (_loadingModels)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: CircularProgressIndicator(),
            ),
          )
        else if (filtered.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    color: Color(0xFF475569),
                    size: 48,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'No models found',
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Tap "Discover Models" to search Ollama, Hugging Face, and local files',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  ),
                ],
              ),
            ),
          )
        else
          ...filtered.map((m) => _buildModelCard(m)),
      ],
    );
  }

  Widget _filter<T>(
    String all,
    T? value,
    List<T> values,
    String Function(T) label,
    ValueChanged<T?> change,
  ) => SizedBox(
    width: 230,
    child: DropdownButton<T?>(
      value: value,
      isExpanded: true,
      dropdownColor: const Color(0xFF1E293B),
      style: const TextStyle(color: Colors.white, fontSize: 12),
      underline: const SizedBox(),
      items: [
        DropdownMenuItem<T?>(value: null, child: Text(all)),
        for (final item in values)
          DropdownMenuItem<T?>(
            value: item,
            child: Text(
              label(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: change,
    ),
  );

  Widget _buildModelCard(ModelEntry m) {
    final progress = _installerService.getProgress(m.id);
    final status = progress?.status ?? m.installStatus;
    final isInstalled = status == ModelInstallStatus.installed;
    final isDownloading = status == ModelInstallStatus.downloading;
    final isInstalling = status == ModelInstallStatus.installing;
    final isVerifying = status == ModelInstallStatus.verifying;
    final isFailed = status == ModelInstallStatus.failed;

    return Card(
      color: const Color(0xFF1E293B),
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: _sourceColor(m.source).withValues(alpha: 0.2),
          child: Icon(
            _sourceIcon(m.source),
            color: _sourceColor(m.source),
            size: 18,
          ),
        ),
        title: Text(
          m.name,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 2),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color:
                        isInstalled
                            ? const Color(0xFF34D399).withValues(alpha: 0.2)
                            : isDownloading || isInstalling || isVerifying
                            ? const Color(0xFF38BDF8).withValues(alpha: 0.2)
                            : isFailed
                            ? const Color(0xFFF87171).withValues(alpha: 0.2)
                            : const Color(0xFF475569).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    isDownloading || isInstalling || isVerifying
                        ? status.displayName
                        : isInstalled
                        ? 'Installed'
                        : 'Not Installed',
                    style: TextStyle(
                      color:
                          isInstalled
                              ? const Color(0xFF34D399)
                              : isDownloading || isInstalling || isVerifying
                              ? const Color(0xFF38BDF8)
                              : isFailed
                              ? const Color(0xFFF87171)
                              : const Color(0xFF94A3B8),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${m.sizeHuman} · ${m.format.displayName}',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 11,
                  ),
                ),
                if (m.quantization != null &&
                    m.quantization != QuantizationLevel.unknown) ...[
                  const SizedBox(width: 8),
                  Text(
                    m.quantization!.label,
                    style: const TextStyle(
                      color: Color(0xFFFBBF24),
                      fontSize: 11,
                    ),
                  ),
                ],
                if (m.contextLength != null && m.contextLength!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    'ctx: ${m.contextLength}',
                    style: const TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
            if (m.capabilities.isNotEmpty) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children:
                    m.capabilities
                        .map(
                          (c) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF818CF8,
                              ).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              c.displayName,
                              style: const TextStyle(
                                color: Color(0xFF818CF8),
                                fontSize: 9.5,
                              ),
                            ),
                          ),
                        )
                        .toList(),
              ),
            ],
          ],
        ),

        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildModelCardActions(m, progress),
          if (m.description.isNotEmpty)
            Text(
              m.description,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
          const SizedBox(height: 8),
          Wrap(
            children: [
              if (m.modelFamily != null && m.modelFamily!.isNotEmpty)
                _infoChip('Family', m.modelFamily!),
              if (m.author != null && m.author!.isNotEmpty)
                _infoChip('Author', m.author!),
              if (m.repoId != null && m.repoId!.isNotEmpty)
                _infoChip('Repo', m.repoId!),
              if (m.ollamaTag != null && m.ollamaTag!.isNotEmpty)
                _infoChip('Ollama Tag', m.ollamaTag!),
              if (m.ggufFileName != null && m.ggufFileName!.isNotEmpty)
                _infoChip('GGUF File', m.ggufFileName!),
              if (m.license != null && m.license!.isNotEmpty)
                _infoChip('License', m.license!),
            ],
          ),
          if (m.installPath != null && m.installPath!.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(
              'Path: ${m.installPath}',
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ],
          if (m.runtimeConfig != null && m.runtimeConfig!.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'Runtime Config:',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            ...m.runtimeConfig!.entries.map(
              (e) => Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 2),
                child: Text(
                  '${e.key}: ${e.value}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 11,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          ],
          if (isDownloading || isInstalling || isVerifying) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress?.progress ?? 0.0,
              backgroundColor: const Color(0xFF0F172A),
              valueColor: const AlwaysStoppedAnimation(Color(0xFF38BDF8)),
              minHeight: 4,
            ),
            const SizedBox(height: 4),
            Text(
              progress?.message ?? 'Processing...',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
            ),
          ],
          if (isFailed) ...[
            const SizedBox(height: 8),
            Text(
              'Error: ${m.metadata?['installError'] ?? 'Unknown error'}',
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildModelCardActions(ModelEntry m, ModelInstallProgress? progress) {
    final status = progress?.status ?? m.installStatus;
    final isInstalled = status == ModelInstallStatus.installed;
    final isDownloading = status == ModelInstallStatus.downloading;
    final isInstalling = status == ModelInstallStatus.installing;
    final isVerifying = status == ModelInstallStatus.verifying;
    final isFailed = status == ModelInstallStatus.failed;
    final isBusy = isDownloading || isInstalling || isVerifying;

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (isInstalled) ...[
          if (m.managedSha256 != null)
            TextButton.icon(
              onPressed: () => _verifyModel(m),
              icon: const Icon(Icons.verified_outlined),
              label: const Text('Verify'),
            ),
          if (m.source == ModelSource.ollama) const Text('Managed by Ollama'),
          if (m.managedSha256 != null) const SizedBox(width: 6),
          if (m.managedSha256 != null)
            IconButton(
              icon: const Icon(
                Icons.delete_outline,
                color: Color(0xFFF87171),
                size: 18,
              ),
              tooltip: 'Uninstall',
              onPressed: () => _confirmUninstall(m),
            ),
        ] else if (isBusy) ...[
          IconButton(
            icon: const Icon(
              Icons.cancel_outlined,
              color: Color(0xFFFBBF24),
              size: 18,
            ),
            tooltip: 'Cancel',
            onPressed: () => _installerService.cancelInstall(m.id),
          ),
        ] else ...[
          FilledButton.icon(
            onPressed:
                m.format == ModelFormat.gguf ? () => _installModel(m) : null,
            icon:
                isFailed
                    ? const Icon(Icons.refresh_rounded, size: 16)
                    : const Icon(Icons.download_rounded, size: 16),
            label: Text(
              isFailed ? 'Retry' : 'Install',
              style: const TextStyle(fontSize: 11.5),
            ),
            style: FilledButton.styleFrom(
              backgroundColor:
                  isFailed ? const Color(0xFFF87171) : const Color(0xFF818CF8),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
            ),
          ),
        ],
      ],
    );
  }

  Widget _infoChip(String label, String value) {
    return Container(
      margin: const EdgeInsets.only(right: 8, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 10.5),
          ),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Color _sourceColor(ModelSource s) {
    switch (s) {
      case ModelSource.ollama:
        return const Color(0xFF38BDF8);
      case ModelSource.huggingFace:
        return const Color(0xFFFFD43B);
      case ModelSource.llamaCpp:
        return const Color(0xFF34D399);
      case ModelSource.localFile:
        return const Color(0xFF818CF8);
      case ModelSource.vllm:
      case ModelSource.tgi:
        return const Color(0xFFF472B6);
      case ModelSource.custom:
        return const Color(0xFFFB923C);
    }
  }

  IconData _sourceIcon(ModelSource s) {
    switch (s) {
      case ModelSource.ollama:
        return Icons.storage_rounded;
      case ModelSource.huggingFace:
        return Icons.hub_rounded;
      case ModelSource.llamaCpp:
        return Icons.code_rounded;
      case ModelSource.localFile:
        return Icons.folder_rounded;
      case ModelSource.vllm:
      case ModelSource.tgi:
        return Icons.cloud_rounded;
      case ModelSource.custom:
        return Icons.settings_rounded;
    }
  }

  Future<void> _installModel(ModelEntry m) async {
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (ctx) => AlertDialog(
              title: const Text('Install GGUF model?'),
              content: Text(
                '${m.name} · ${m.sizeHuman}\n${m.source == ModelSource.localFile ? "Makaw will make a verified copy. The original will not change." : "Download this variant into Makaw storage and check its publisher SHA-256."}',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Install'),
                ),
              ],
            ),
      );
      if (confirmed != true || !mounted) return;
      final result = await _installerService.installModel(m);
      try {
        await _modelRepo.upsertEntry(result);
      } catch (_) {
        await _installerService.uninstallModel(result);
        rethrow;
      }
      await _loadModels();
      if (mounted) MakawToast.success(context, 'Installed ${m.name}');
    } catch (e) {
      if (!mounted) return;
      MakawToast.error(context, 'Install error: $e');
    }
  }

  Future<void> _confirmUninstall(ModelEntry m) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF0F172A),
            title: const Text(
              'Uninstall Model',
              style: TextStyle(color: Colors.white, fontSize: 15),
            ),
            content: Text(
              'Delete only the verified Makaw copy of ${m.name}? The original file will not be removed.',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF87171),
                ),
                child: const Text('Uninstall'),
              ),
            ],
          ),
    );
    if (confirmed == true) {
      await _uninstallModel(m);
    }
  }

  Future<void> _uninstallModel(ModelEntry m) async {
    try {
      await _installerService.uninstallModel(m);
      await _modelRepo.deleteEntry(m.id);
      await _loadModels();
      if (mounted) MakawToast.success(context, 'Uninstalled ${m.name}');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Uninstall failed: $e');
    }
  }

  Future<void> _verifyModel(ModelEntry m) async {
    try {
      final ok = await _installerService.verifyIntegrity(m);
      if (!mounted) return;
      if (ok) {
        MakawToast.success(context, 'GGUF header and SHA-256 verified');
      } else {
        MakawToast.error(context, 'Model is missing or has changed');
      }
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Verification failed: $e');
    }
  }
}
