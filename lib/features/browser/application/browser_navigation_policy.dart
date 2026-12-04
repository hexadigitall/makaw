/// Unified, auditable decision policy for Browser main-frame navigation,
/// `onCreateWindow` popup/tab routing, `onLoadStart` consistency, and
/// download-journey tab ownership (SH1-R1).
///
/// Pure Dart (zero Flutter UI dependencies) so every rule can be verified
/// deterministically in host unit tests and shared across WebView callbacks.
enum MainNavigationAction { allow, cancel, launchExternal, loadFallback }

class MainNavigationDecision {
  final MainNavigationAction action;
  final String? fallbackUrl;
  final String reason;

  const MainNavigationDecision(this.action, {this.fallbackUrl, this.reason = ''});
}

enum CreateWindowActionKind { deny, launchExternal, loadInCurrentTab, openNewTab }

class CreateWindowDecision {
  final CreateWindowActionKind action;
  final String reason;

  const CreateWindowDecision(this.action, {this.reason = ''});
}

class BrowserNavigationPolicy {
  BrowserNavigationPolicy._();

  static const trustedHosts = <String>{
    'google.com', 'gstatic.com', 'googleapis.com', 'googleusercontent.com',
    'googlevideo.com', 'youtube.com', 'youtu.be', 'ytimg.com', 'ggpht.com',
    'bing.com', 'live.com', 'microsoft.com', 'microsoftonline.com',
    'office.com', 'msn.com', 'duckduckgo.com', 'yahoo.com', 'yandex.com',
    'openai.com', 'chatgpt.com', 'anthropic.com', 'claude.ai',
    'perplexity.ai', 'gemini.google.com', 'labs.google', 'copilot.microsoft.com',
    'facebook.com', 'fbcdn.net', 'instagram.com', 'cdninstagram.com',
    'twitter.com', 'x.com', 'twimg.com', 'linkedin.com', 'licdn.com',
    'reddit.com', 'redd.it', 'redditstatic.com',
    'amazon.com', 'media-amazon.com', 'apple.com', 'icloud.com',
    'github.com', 'githubusercontent.com', 'github.io',
    'stackoverflow.com', 'cloudflare.com', 'wikipedia.org', 'wikimedia.org',
    'netflix.com', 'spotify.com', 'discord.com', 'telegram.org',
  };

  static const _authWhitelistHosts = <String>[
    'accounts.google.com',
    'facebook.com',
    'github.com',
    'apple.com',
    'login.microsoftonline.com',
    'auth0.com',
    'okta.com',
    'login.salesforce.com',
  ];

  static const _blockedRedirectHosts = <String>[
    'popads.net', 'popcash.net', 'exoclick.com', 'propellerads.com',
    'adsterra.com', 'hilltopads.com', 'clickadu.com', 'trafficjunky.com',
    'juicyads.com', 'trafficfactory.com', 'galaksion.com', 'monuanceli.com',
    'surmounttemperbooklet.com', 'lievestcrasser.com', 'responservbzh.icu',
    'acscdn.com', 'd33f51dyacx7bd.cloudfront.net', 'dpjf9a2rbjbvp.cloudfront.net',
    'casino.com', 'isatissalaam.cyou', 'alwingulla.com', 'monetag.com',
    'onclickmega.com', 'adnxs.com', 'criteo.com', 'pubmatic.com',
    'outbrain.com', 'taboola.com', 'revcontent.com', 'mgid.com', 'spotx.tv',
    'smartadserver.com', 'rubiconproject.com', 'indexww.com', 'openx.net',
    'casalemedia.com', 'bidswitch.net', 'sharethrough.com', 'teads.tv',
    'connatix.com', 'moatads.com', 'doubleverify.com', 'iasds01.com',
  ];

  // Matched strictly against hostname labels, never article paths.
  static const _blockedHostKeywords = <String>[
    'popunder', 'clickunder', 'popads', 'popcash',
    'isatissalaam', 'alwingulla', 'monetag',
    '1xbet', 'bet9ja', 'betway', 'bet365',
    'casino', 'gambling', 'slots', 'betting',
  ];

  static const _spamTlds = <String>[
    '.cyou', '.hair', '.beauty', '.skin', '.rest',
    '.quest', '.monster', '.buzz', '.click',
  ];

  static const _downloadExtensions = <String>{
    '.mp4', '.mkv', '.avi', '.mov', '.webm', '.flv', '.wmv', '.3gp', '.m4v',
    '.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg', '.opus',
    '.pdf', '.epub', '.mobi', '.azw3', '.djvu',
    '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.rtf', '.odt', '.csv', '.txt',
    '.zip', '.rar', '.7z', '.tar', '.gz', '.bz2', '.xz', '.apk', '.xapk',
    '.iso', '.dmg', '.msi', '.deb', '.rpm',
  };

  static const _downloadJourneyHostTokens = <String>[
    'downloadwella', 'sabishare', 'mediafire', 'mega.nz', 'gofile.io',
    'pixeldrain', 'krakenfiles', 'sendspace', 'uploadhaven', 'rapidgator',
    '1fichier', 'workupload', 'qiwi.gg', 'buzzheavier', 'filemoon',
    'streamtape', 'mixdrop', 'vidcloud', 'doodstream', 'd000d', 'dood.',
    'terabox', 'anonfiles', 'bayfiles', 'usersdrive', 'uploady', 'hexload',
    'katfile', 'nitroflare', 'turbobit', 'dropgalaxy', 'racaty', 'dailyuploads',
    'file-upload', 'up-load', 'dl.', 'download.', 'cdn-dl', 'files.',
  ];

  static const _downloadJourneyPathSegments = <String>[
    '/download', '/downloads/', '/dl/', '/getfile', '/get-file', '/file/',
    '/files/', '/f/', '/d/', '/attachment', '/direct/', '/stream/',
    '/episode', '/season', '/movie', '/video', '/watch', '/go/', '/out/',
  ];

  static String _normalizeHost(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return '';
    return uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  }

  static bool isLoopbackHost(String host) =>
      host == '127.0.0.1' || host == 'localhost' || host == '::1';

  static bool isTrustedHost(String url) {
    final host = _normalizeHost(url);
    if (host.isEmpty) return false;
    var h = host;
    while (h.isNotEmpty) {
      if (trustedHosts.contains(h)) return true;
      final dot = h.indexOf('.');
      if (dot < 0) break;
      h = h.substring(dot + 1);
    }
    return false;
  }

  static bool _matchesDomain(String host, String domain) {
    return host == domain || host.endsWith('.$domain');
  }

  /// Checks whether [url] targets a known spam/ad/popup redirect **host**.
  /// Never matches benign English words inside URL paths (e.g.
  /// `/guides/malware-prevention`).
  static bool isBlockedRedirect(String url) {
    if (url.isEmpty || url == 'about:blank') return false;
    final lower = url.trim().toLowerCase();
    final uri = Uri.tryParse(lower);
    final host = (uri?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');
    if (host.isEmpty || isLoopbackHost(host) || isTrustedHost(lower)) {
      return false;
    }

    for (final d in _blockedRedirectHosts) {
      if (_matchesDomain(host, d)) return true;
    }
    for (final kw in _blockedHostKeywords) {
      if (host.contains(kw)) return true;
    }
    for (final tld in _spamTlds) {
      if (host.endsWith(tld)) return true;
    }
    return false;
  }

  /// Extracts the primary registrable domain stem (e.g. `naijaprey` from
  /// `naijaprey.tv` or `dl.naijaprey.net`).
  static String _brandStem(String host) {
    final clean = host.replaceFirst(RegExp(r'^(www|m|dl|cdn|files|s\d+)\.'), '');
    final parts = clean.split('.').where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) return clean;
    // Handle common two-part ccSLDs like `.co.uk`, `.com.ng`.
    final last = parts.last;
    final secondLast = parts[parts.length - 2];
    if (parts.length >= 3 &&
        last.length == 2 &&
        const {'co', 'com', 'net', 'org', 'gov', 'edu'}.contains(secondLast)) {
      return parts[parts.length - 3];
    }
    return secondLast;
  }

  /// True when [currentUrl] and [targetUrl] belong to the same site (same host
  /// or parent/subdomain relationship).
  static bool isSameSite(String? currentUrl, String targetUrl) {
    if (currentUrl == null || currentUrl.isEmpty) return false;
    final cur = _normalizeHost(currentUrl);
    final target = _normalizeHost(targetUrl);
    if (cur.isEmpty || target.isEmpty) return false;
    return cur == target || cur.endsWith('.$target') || target.endsWith('.$cur');
  }

  /// True when [currentUrl] and [targetUrl] share a distinctive brand stem
  /// across different mirror TLDs or variants (e.g. `naijaprey.tv` ->
  /// `naijaprey.net`, or `o2tvseries.com` -> `o2tvseries4u.com`).
  static bool isSameBrandMirror(String? currentUrl, String targetUrl) {
    if (currentUrl == null || currentUrl.isEmpty) return false;
    final cur = _normalizeHost(currentUrl);
    final target = _normalizeHost(targetUrl);
    if (cur.isEmpty || target.isEmpty || isLoopbackHost(cur) || isLoopbackHost(target)) {
      return false;
    }
    if (cur == target) return false;
    final curStem = _brandStem(cur);
    final targetStem = _brandStem(target);
    if (curStem.length < 5 || targetStem.length < 5) return false;
    return curStem == targetStem ||
        (curStem.length >= 6 && targetStem.startsWith(curStem)) ||
        (targetStem.length >= 6 && curStem.startsWith(targetStem));
  }

  /// True when [url] represents a download step, direct file URL, or known
  /// download/file-locker handoff that belongs in the active tab rather than
  /// spawning extra tabs on every tap.
  static bool isDownloadJourneyUrl(String url, {String? currentUrl}) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    final path = uri.path.toLowerCase();
    final query = uri.query.toLowerCase();

    for (final ext in _downloadExtensions) {
      if (path.endsWith(ext)) return true;
    }
    if (query.contains('download=') ||
        query.contains('dl=1') ||
        query.contains('attachment=')) {
      return true;
    }
    for (final token in _downloadJourneyHostTokens) {
      if (host.contains(token)) return true;
    }
    for (final seg in _downloadJourneyPathSegments) {
      if (path.contains(seg)) return true;
    }
    if (isSameBrandMirror(currentUrl, url)) {
      return true;
    }
    return false;
  }

  /// Single decision path for `shouldOverrideUrlLoading`.
  static MainNavigationDecision decideMainNavigation({
    required String targetUrl,
    String? currentUrl,
    required bool contentBlocked,
    required bool adBlocked,
  }) {
    final trimmed = targetUrl.trim();
    if (trimmed.isEmpty) {
      return const MainNavigationDecision(MainNavigationAction.cancel, reason: 'empty');
    }
    if (!trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://') &&
        !trimmed.startsWith('about:')) {
      if (trimmed.startsWith('intent://')) {
        final fallbackMatch = RegExp(r'browser_fallback_url=([^;]+)').firstMatch(trimmed);
        if (fallbackMatch != null) {
          return MainNavigationDecision(
            MainNavigationAction.loadFallback,
            fallbackUrl: Uri.decodeComponent(fallbackMatch.group(1)!),
            reason: 'intent-fallback',
          );
        }
      }
      return const MainNavigationDecision(
        MainNavigationAction.launchExternal,
        reason: 'non-http-scheme',
      );
    }

    final host = _normalizeHost(trimmed);
    if (isLoopbackHost(host) || isTrustedHost(trimmed)) {
      return const MainNavigationDecision(MainNavigationAction.allow, reason: 'trusted');
    }
    if (isSameSite(currentUrl, trimmed)) {
      return const MainNavigationDecision(MainNavigationAction.allow, reason: 'same-site');
    }
    if (contentBlocked || adBlocked || isBlockedRedirect(trimmed)) {
      return const MainNavigationDecision(MainNavigationAction.cancel, reason: 'blocked-host');
    }

    final lower = trimmed.toLowerCase();
    if (lower.contains('adurl=') || lower.contains('clickid=')) {
      return const MainNavigationDecision(MainNavigationAction.cancel, reason: 'ad-click-param');
    }

    final isAuthHost = _authWhitelistHosts.any((w) => _matchesDomain(host, w));
    if (!isAuthHost) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.queryParameters.isNotEmpty) {
        for (final key in const ['url', 'redirect', 'go', 'dest']) {
          final dest = uri.queryParameters[key];
          if (dest != null && dest.isNotEmpty && isBlockedRedirect(dest)) {
            return const MainNavigationDecision(
              MainNavigationAction.cancel,
              reason: 'blocked-redirect-param',
            );
          }
        }
      }
    }

    return const MainNavigationDecision(MainNavigationAction.allow, reason: 'allowed');
  }

  /// Single decision path for `onLoadStart` so it never contradicts
  /// `shouldOverrideUrlLoading`.
  static bool shouldAbortLoadStart({
    required String url,
    required bool contentBlocked,
    required bool adBlocked,
  }) {
    if (url.isEmpty || url == 'about:blank') return false;
    final host = _normalizeHost(url);
    if (isLoopbackHost(host) || isTrustedHost(url)) return false;
    return isBlockedRedirect(url) || contentBlocked || adBlocked;
  }

  /// Single decision path for `onCreateWindow`.
  ///
  /// The WebView callback should ALWAYS return `false` unless it mounts a real
  /// child `InAppWebView(windowId: request.windowId)`, so declining or routing
  /// in Flutter never leaks a pending Android WebView transport.
  static CreateWindowDecision decideCreateWindow({
    required String targetUrl,
    String? currentUrl,
    required bool inFront,
    required bool hasGesture,
    required bool contentBlocked,
    required bool adBlocked,
    bool shouldPerformDownload = false,
  }) {
    if (!inFront) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'background-tab');
    }
    final trimmed = targetUrl.trim();
    if (trimmed.isEmpty || trimmed == 'about:blank') {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'blank-window');
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return hasGesture
          ? const CreateWindowDecision(CreateWindowActionKind.launchExternal, reason: 'external-scheme')
          : const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'unrequested-scheme');
    }
    if (!hasGesture) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'no-user-gesture');
    }
    if (isBlockedRedirect(trimmed) || contentBlocked || adBlocked) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'blocked-popup');
    }

    // Keep download journeys, file-host handoffs, and cross-TLD brand mirrors
    // (e.g. naijaprey.tv -> naijaprey.net / downloadwella) inside the current
    // tab so every tap does not spawn another tab.
    if (shouldPerformDownload ||
        isDownloadJourneyUrl(trimmed, currentUrl: currentUrl)) {
      return const CreateWindowDecision(
        CreateWindowActionKind.loadInCurrentTab,
        reason: 'download-or-mirror-journey',
      );
    }

    // Explicit user-gestured target="_blank" to a non-download page opens cleanly
    // in a new tab preserving the initiating tab's profile (regular vs incognito).
    return const CreateWindowDecision(
      CreateWindowActionKind.openNewTab,
      reason: 'explicit-new-tab',
    );
  }

  /// Clean, non-blocking `AT_DOCUMENT_START` navigation guard script.
  ///
  /// - Never calls `preventDefault()` or `stopPropagation()` on user clicks
  ///   (so first-tap links and scripted buttons always fire immediately).
  /// - Passively observes clicks on regular same-tab `<a href>` links and
  ///   squashes parasitic piggyback `window.open(...)` calls triggered during
  ///   that same click (the exact dual-action popup hijack pattern).
  /// - Blocks `location.replace` / `location.assign` / `window.open` only when
  ///   the target **hostname** matches a known spam/popup network.
  static String buildNavigationGuardScript() => '''
(function(){
  try {
    var locHost = (window.location.hostname || '').toLowerCase();
    var whitelist = ['google.com','accounts.google.com','consent.google.com',
      'play.google.com','myaccount.google.com','github.com','facebook.com',
      'apple.com','microsoftonline.com'];
    for (var i = 0; i < whitelist.length; i++) {
      if (locHost === whitelist[i] || locHost.endsWith('.' + whitelist[i])) return;
    }
  } catch(e) {}

  try {
    var _blockedHostKw = [
      'popunder','clickunder','popads','popcash','adsterra',
      'monetag','propellerads','exoclick','adcash','onclickmega',
      'trafficjunky','adxcore','adnxs','zeroredirect','smartadserver',
      'doubleclick','isatissalaam','alwingulla','1xbet','bet9ja','betway','bet365'
    ];
    var _spamTlds = ['.cyou','.hair','.beauty','.skin','.rest','.quest','.monster','.buzz','.click'];

    function _extractHost(raw) {
      try {
        return new URL(raw, window.location.href).hostname.toLowerCase();
      } catch(e) {
        return '';
      }
    }

    function _isBadRedirectHost(url) {
      if (!url || typeof url !== 'string') return false;
      var host = _extractHost(url);
      if (!host || host === '127.0.0.1' || host === 'localhost') return false;
      for (var k = 0; k < _blockedHostKw.length; k++) {
        if (host.indexOf(_blockedHostKw[k]) >= 0) return true;
      }
      for (var t = 0; t < _spamTlds.length; t++) {
        if (host.endsWith(_spamTlds[t])) return true;
      }
      return false;
    }

    // Passive click observer: records when the user taps an ordinary same-tab
    // <a href> link so piggyback window.open() popups riding that tap are
    // suppressed without ever blocking or delaying the user's real navigation.
    var _lastSameTabClick = null;
    document.addEventListener('click', function(e) {
      try {
        var el = e.target && e.target.closest ? e.target.closest('a[href]') : null;
        if (!el) {
          _lastSameTabClick = null;
          return;
        }
        var rawHref = (el.getAttribute('href') || '').trim();
        var tgt = (el.getAttribute('target') || '').trim().toLowerCase();
        var isNavigable = rawHref.length > 0 &&
            rawHref.charAt(0) !== '#' &&
            rawHref.toLowerCase().indexOf('javascript:') !== 0;
        if (isNavigable && (!tgt || tgt === '_self')) {
          _lastSameTabClick = { ts: Date.now(), href: el.href || rawHref };
        } else {
          _lastSameTabClick = null;
        }
      } catch(err) {}
    }, { capture: true, passive: true });

    var origReplace = window.location.replace.bind(window.location);
    var origAssign = window.location.assign.bind(window.location);
    window.location.replace = function(url) {
      if (_isBadRedirectHost(url)) return;
      origReplace(url);
    };
    window.location.assign = function(url) {
      if (_isBadRedirectHost(url)) return;
      origAssign(url);
    };

    var origOpen = window.open.bind(window);
    window.open = function(url, target, features) {
      if (_isBadRedirectHost(url)) return null;
      if (_lastSameTabClick && (Date.now() - _lastSameTabClick.ts) < 300) {
        var resolved = '';
        try { resolved = url ? new URL(url, window.location.href).href : ''; } catch(err) {}
        if (!resolved || resolved === 'about:blank' || resolved !== _lastSameTabClick.href) {
          return null;
        }
      }
      var evt = window.event;
      if ((!evt || evt.isTrusted === false) && (!url || url === 'about:blank')) {
        return null;
      }
      return origOpen(url, target, features);
    };

    // Neutralize invisible full-screen clickjack overlays without touching
    // visible dialogs, consent banners, or active video playback.
    function removeClickjackOverlays() {
      try {
        var vids = document.getElementsByTagName('video');
        for (var v = 0; v < vids.length; v++) {
          if (!vids[v].paused && !vids[v].ended) return;
        }
        var root = document.body;
        if (!root) return;
        var w = window.innerWidth || document.documentElement.clientWidth;
        var h = window.innerHeight || document.documentElement.clientHeight;
        var children = root.children;
        for (var i = 0; i < children.length; i++) {
          var el = children[i];
          var tag = el.tagName;
          if (tag !== 'DIV' && tag !== 'IFRAME' && tag !== 'A') continue;
          var style = window.getComputedStyle(el);
          if (style.position === 'fixed' || style.position === 'absolute') {
            var z = parseInt(style.zIndex, 10);
            if (z > 999) {
              var rect = el.getBoundingClientRect();
              if (rect.width >= w * 0.8 && rect.height >= h * 0.8) {
                var op = parseFloat(style.opacity);
                var bg = style.backgroundColor;
                if (op < 0.15 || bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)') {
                  el.style.setProperty('display', 'none', 'important');
                }
              }
            }
          }
        }
      } catch(e) {}
    }

    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', removeClickjackOverlays);
    } else {
      setTimeout(removeClickjackOverlays, 600);
    }
    if (window._makawTapjackTimer) clearInterval(window._makawTapjackTimer);
    window._makawTapjackTimer = setInterval(removeClickjackOverlays, 6000);
  } catch(e) {}
})();
''';
}
