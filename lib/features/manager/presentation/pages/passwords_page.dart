import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../browser/data/services/password_service.dart';

class PasswordsPage extends StatefulWidget {
  const PasswordsPage({super.key, this.service});

  final PasswordService? service;

  @override
  State<PasswordsPage> createState() => _PasswordsPageState();
}

class _PasswordsPageState extends State<PasswordsPage>
    with WidgetsBindingObserver {
  PasswordService get _service => widget.service ?? passwordService;

  List<PasswordEntry> _entries = [];
  bool _isLoading = true;
  bool _hasPin = true;
  bool _storageUnavailable = false;
  String _query = '';
  BuildContext? _entrySheetContext;
  final _searchController = TextEditingController();

  bool get _isLocked => _service.isLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addLockListener(_onServiceLockChanged);
    _checkLock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.removeLockListener(_onServiceLockChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _service.lock();
    }
  }

  void _onServiceLockChanged() {
    if (!mounted) return;
    if (_service.isLocked) {
      final sheetCtx = _entrySheetContext;
      _entrySheetContext = null;
      if (sheetCtx != null && sheetCtx.mounted) {
        Navigator.of(sheetCtx).pop();
      }
      setState(() {
        _entries = [];
        _query = '';
        _searchController.clear();
      });
    } else {
      setState(() {});
    }
  }

  Future<void> _checkLock() async {
    try {
      final configured = await _service.hasPin();
      if (!mounted) return;
      _hasPin = configured;
      _storageUnavailable = false;
      if (!_service.isLocked) {
        await _load();
        return;
      }
      setState(() => _isLoading = false);
      if (!configured) {
        await _showCreatePinDialog();
      }
    } catch (_) {
      _service.lock();
      if (!mounted) return;
      setState(() {
        _entries = [];
        _storageUnavailable = true;
        _isLoading = false;
      });
    }
  }

  Future<void> _showCreatePinDialog() async {
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreatePinDialog(service: _service),
    );
    if (created == true && mounted) {
      setState(() {
        _hasPin = true;
        _storageUnavailable = false;
      });
      await _load();
    }
  }

  Future<void> _showUnlockDialog() async {
    final unlocked = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UnlockPinDialog(service: _service),
    );
    if (unlocked == true && mounted) {
      await _load();
    }
  }

  Future<void> _load() async {
    if (_isLocked) {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
      }
      return;
    }
    setState(() => _isLoading = true);
    try {
      var items = await _service.getAll();
      final q = _query.trim().toLowerCase();
      if (q.isNotEmpty) {
        items = items
            .where(
              (e) =>
                  e.domain.toLowerCase().contains(q) ||
                  e.username.toLowerCase().contains(q),
            )
            .toList();
      }
      if (mounted) {
        setState(() {
          _entries = _isLocked ? [] : items;
          _isLoading = false;
        });
      }
    } on PasswordVaultLockedException {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
        _toast('Could not read saved passwords');
      }
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF334155),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: _isLocked
            ? const Text(
                'Passwords',
                style: TextStyle(color: Colors.white, fontSize: 17),
              )
            : TextField(
                controller: _searchController,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                decoration: const InputDecoration(
                  hintText: 'Search passwords',
                  hintStyle: TextStyle(color: Colors.white38, fontSize: 16),
                  border: InputBorder.none,
                  prefixIcon: Icon(
                    Icons.search,
                    color: Colors.white38,
                    size: 22,
                  ),
                  prefixIconConstraints: BoxConstraints(minWidth: 40),
                ),
                onChanged: (v) {
                  _query = v.trim();
                  _load();
                },
              ),
        actions: [
          if (_isLocked)
            IconButton(
              icon: const Icon(Icons.lock_open, color: Color(0xFFF472B6)),
              tooltip: _hasPin ? 'Unlock' : 'Set PIN',
              onPressed: _hasPin ? _showUnlockDialog : _showCreatePinDialog,
            )
          else ...[
            if (_query.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white70),
                onPressed: () {
                  _searchController.clear();
                  _query = '';
                  _load();
                },
              ),
            IconButton(
              icon: const Icon(Icons.lock_outline, color: Colors.white70),
              tooltip: 'Lock vault',
              onPressed: _service.lock,
            ),
            IconButton(
              icon: const Icon(Icons.add, color: Color(0xFFF472B6)),
              tooltip: 'Add password',
              onPressed: _showAddDialog,
            ),
          ],
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFF472B6)),
            )
          : _isLocked
          ? _buildLockedState()
          : _entries.isEmpty
          ? _buildEmptyState()
          : _buildList(),
    );
  }

  Widget _buildLockedState() {
    final subtitle = _storageUnavailable
        ? 'Secure storage is unavailable. Saved passwords remain locked.'
        : _hasPin
        ? 'Enter your PIN to view saved passwords'
        : 'Set a master PIN to access saved passwords';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 72, color: Colors.white24),
            const SizedBox(height: 20),
            const Text(
              'Passwords are locked',
              style: TextStyle(color: Colors.white70, fontSize: 17),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38, fontSize: 13),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF472B6),
              ),
              onPressed: _hasPin ? _showUnlockDialog : _showCreatePinDialog,
              icon: const Icon(Icons.lock_open),
              label: Text(_hasPin ? 'Unlock' : 'Set PIN'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.password, size: 64, color: Colors.white24),
          const SizedBox(height: 16),
          Text(
            _query.isNotEmpty ? 'No results' : 'No saved passwords',
            style: const TextStyle(color: Colors.white54, fontSize: 16),
          ),
          const SizedBox(height: 8),
          const Text(
            'Saved login credentials will appear here',
            style: TextStyle(color: Colors.white38, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _entries.length,
      itemBuilder: (_, i) {
        final e = _entries[i];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: const Color(0xFF1E293B),
            child: Text(
              e.domain.isNotEmpty ? e.domain[0].toUpperCase() : '?',
              style: const TextStyle(
                color: Color(0xFFF472B6),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          title: Text(
            e.domain,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
          subtitle: Text(
            '${e.username}  •  ••••••••',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.more_vert, color: Colors.white38, size: 18),
            onPressed: () => _showEntrySheet(e),
          ),
          onTap: () => _showEntrySheet(e),
        );
      },
    );
  }

  Future<void> _showAddDialog() async {
    if (_isLocked) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordEditorDialog(service: _service),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }

  void _showEntrySheet(PasswordEntry e) {
    if (_isLocked) return;
    bool reveal = false;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          _entrySheetContext = ctx;
          if (_isLocked) {
            return const SizedBox.shrink();
          }
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    e.domain,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    reveal ? e.password : '••••••••',
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 13,
                    ),
                  ),
                ),
                _actionTile(
                  reveal ? Icons.visibility_off : Icons.visibility,
                  reveal ? 'Hide password' : 'Reveal password',
                  () => setSheetState(() => reveal = !reveal),
                ),
                _actionTile(Icons.content_copy, 'Copy username', () {
                  Clipboard.setData(ClipboardData(text: e.username));
                  Navigator.of(ctx).pop();
                  _toast('Username copied');
                }),
                _actionTile(Icons.lock_outline, 'Copy password', () {
                  Clipboard.setData(ClipboardData(text: e.password));
                  Navigator.of(ctx).pop();
                  _toast('Password copied');
                }),
                _actionTile(Icons.edit_outlined, 'Edit', () {
                  Navigator.of(ctx).pop();
                  _showEditDialog(e);
                }),
                _actionTile(
                  Icons.delete_outline,
                  'Delete',
                  () async {
                    try {
                      await _service.delete(e.id);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _load();
                    } catch (_) {
                      _toast('Could not delete password');
                    }
                  },
                  color: const Color(0xFFF87171),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() => _entrySheetContext = null);
  }

  Widget _actionTile(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) {
    return ListTile(
      leading: Icon(icon, color: color ?? Colors.white70, size: 22),
      title: Text(
        label,
        style: TextStyle(color: color ?? Colors.white, fontSize: 14),
      ),
      onTap: onTap,
      dense: true,
    );
  }

  Future<void> _showEditDialog(PasswordEntry e) async {
    if (_isLocked) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordEditorDialog(service: _service, existing: e),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }
}

class _CreatePinDialog extends StatefulWidget {
  const _CreatePinDialog({required this.service});

  final PasswordService service;

  @override
  State<_CreatePinDialog> createState() => _CreatePinDialogState();
}

class _CreatePinDialogState extends State<_CreatePinDialog> {
  final _pinCtl = TextEditingController();
  final _confirmCtl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _pinCtl.dispose();
    _confirmCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: const Text(
        'Create a master PIN',
        style: TextStyle(color: Colors.white, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Set a master PIN (at least 4 digits) to protect saved passwords.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('create-pin-field'),
            controller: _pinCtl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Master PIN',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
              hintText: '••••',
              hintStyle: TextStyle(color: Colors.white38),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('confirm-pin-field'),
            controller: _confirmCtl,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Confirm PIN',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
              hintText: '••••',
              hintStyle: TextStyle(color: Colors.white38),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _pinCtl.clear();
            _confirmCtl.clear();
            Navigator.of(context).pop(false);
          },
          child: const Text(
            'Cancel',
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        TextButton(
          onPressed: () async {
            final pin = _pinCtl.text.trim();
            final confirm = _confirmCtl.text.trim();
            if (pin.length < 4) {
              setState(() => _errorText = 'PIN must be at least 4 digits');
              return;
            }
            if (pin != confirm) {
              setState(() => _errorText = 'PINs do not match');
              return;
            }
            try {
              await widget.service.setPin(pin);
              _pinCtl.clear();
              _confirmCtl.clear();
              if (context.mounted) Navigator.of(context).pop(true);
            } catch (_) {
              widget.service.lock();
              if (mounted) {
                setState(
                  () => _errorText =
                      'Could not save PIN in secure storage. Vault stays locked.',
                );
              }
            }
          },
          child: const Text(
            'Set PIN',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}

class _UnlockPinDialog extends StatefulWidget {
  const _UnlockPinDialog({required this.service});

  final PasswordService service;

  @override
  State<_UnlockPinDialog> createState() => _UnlockPinDialogState();
}

class _UnlockPinDialogState extends State<_UnlockPinDialog> {
  final _ctl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: const Text(
        'Enter master PIN',
        style: TextStyle(color: Colors.white, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('unlock-pin-field'),
            controller: _ctl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: '••••',
              hintStyle: TextStyle(color: Colors.white38),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _ctl.clear();
            Navigator.of(context).pop(false);
          },
          child: const Text(
            'Cancel',
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        TextButton(
          onPressed: () async {
            try {
              final unlocked = await widget.service.unlockWithPin(_ctl.text);
              if (unlocked) {
                _ctl.clear();
                if (context.mounted) Navigator.of(context).pop(true);
              } else if (mounted) {
                setState(() => _errorText = 'Incorrect PIN');
              }
            } catch (_) {
              widget.service.lock();
              if (mounted) {
                setState(
                  () => _errorText =
                      'Secure storage unavailable. Vault remains locked.',
                );
              }
            }
          },
          child: const Text(
            'Unlock',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}

class _PasswordEditorDialog extends StatefulWidget {
  const _PasswordEditorDialog({required this.service, this.existing});

  final PasswordService service;
  final PasswordEntry? existing;

  @override
  State<_PasswordEditorDialog> createState() => _PasswordEditorDialogState();
}

class _PasswordEditorDialogState extends State<_PasswordEditorDialog> {
  late final TextEditingController _domainCtl;
  late final TextEditingController _userCtl;
  late final TextEditingController _passCtl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _domainCtl = TextEditingController(text: widget.existing?.domain ?? '');
    _userCtl = TextEditingController(text: widget.existing?.username ?? '');
    _passCtl = TextEditingController(text: widget.existing?.password ?? '');
  }

  @override
  void dispose() {
    _domainCtl.dispose();
    _userCtl.dispose();
    _passCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: Text(
        existing == null ? 'Add password' : 'Edit password',
        style: const TextStyle(color: Colors.white, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _domainCtl,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Domain',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _userCtl,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Username',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _passCtl,
            style: const TextStyle(color: Colors.white),
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text(
            'Cancel',
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        TextButton(
          onPressed: () async {
            final domain = _domainCtl.text.trim();
            final user = _userCtl.text.trim();
            final pass = _passCtl.text;
            if (domain.isEmpty || user.isEmpty || pass.isEmpty) {
              setState(
                () => _errorText = 'Domain, username, and password are required',
              );
              return;
            }
            try {
              if (existing == null) {
                final url =
                    domain.contains('://') ? domain : 'https://$domain';
                await widget.service.save(url, user, pass);
              } else {
                final url = domain == existing.domain && existing.url.isNotEmpty
                    ? existing.url
                    : (domain.contains('://') ? domain : 'https://$domain');
                await widget.service.update(
                  existing.id,
                  url: url,
                  username: user,
                  password: pass,
                );
              }
              if (context.mounted) Navigator.of(context).pop(true);
            } catch (_) {
              if (mounted) {
                setState(() => _errorText = 'Could not save password');
              }
            }
          },
          child: const Text(
            'Save',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}
