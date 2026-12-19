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

enum CreateWindowActionKind {
  deny,
  launchExternal,
  loadInCurrentTab,
  openNewTab,

  /// Mount the real child `InAppWebView(windowId: ...)` for a blank window
  /// opened by a genuine button/control tap (OAuth-style flows open
  /// `about:blank` first and navigate the popup afterwards, so there is no
  /// URL to recover into the current tab). The caller owns exactly one
  /// mounted popup page and must return `true` only while it is mounted.
  mountPopupWindow,
}

class CreateWindowDecision {
  final CreateWindowActionKind action;
  final String reason;

  /// URL to load when [action] is [CreateWindowActionKind.loadInCurrentTab].
  /// A blank popup can recover the user's intended link from [lastTappedHref].
  final String? resolvedUrl;

  const CreateWindowDecision(this.action, {this.reason = '', this.resolvedUrl});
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
    'zentrova.dev', 'excavatenearbywand.com',
    'casino.com', 'isatissalaam.cyou', 'alwingulla.com', 'monetag.com',
    'onclickmega.com', 'adnxs.com', 'criteo.com', 'pubmatic.com',
    'outbrain.com', 'taboola.com', 'revcontent.com', 'mgid.com', 'spotx.tv',
    'smartadserver.com', 'rubiconproject.com', 'indexww.com', 'openx.net',
    'casalemedia.com', 'bidswitch.net', 'sharethrough.com', 'teads.tv',
    'connatix.com', 'moatads.com', 'doubleverify.com', 'iasds01.com',
    'crudychello.com',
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
        (targetStem.length >= 6 && curStem.startsWith(targetStem)) ||
        // Brand re-spelled with a prefix on its mirror domain
        // (thenkiri.com -> nkiri.ink).
        (targetStem.length >= 5 && curStem.endsWith(targetStem)) ||
        (curStem.length >= 5 && targetStem.endsWith(curStem));
  }

  /// True when a download from [fileUrl] is requested by [pageUrl] on a
  /// context the browser already trusts: same site, same brand mirror, a
  /// trusted host, or a known download/file-locker handoff.
  static bool isSafeDownloadContext(String pageUrl, String fileUrl) {
    return isSameSite(pageUrl, fileUrl) ||
        isSameBrandMirror(pageUrl, fileUrl) ||
        isTrustedHost(pageUrl) ||
        isTrustedHost(fileUrl) ||
        isDownloadJourneyUrl(fileUrl, currentUrl: pageUrl);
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

  static final RegExp _rotatingAdScriptPattern = RegExp(
    r'/[a-f0-9]{24,40}/invoke\.js(\?|$)',
    caseSensitive: false,
  );

  /// Evaluates third-party subresource requests (`shouldInterceptRequest`) to
  /// neutralize ad/popup/screen-blocker scripts before they download or execute,
  /// while leaving main-frame navigations, same-site assets, and trusted CDNs untouched.
  static bool isBlockedSubresource({
    required String requestUrl,
    String? currentUrl,
    bool isForMainFrame = false,
    required bool contentBlocked,
    required bool adBlocked,
  }) {
    if (isForMainFrame) return false;
    final trimmed = requestUrl.trim();
    if (trimmed.isEmpty) return false;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return false;
    }
    final host = _normalizeHost(trimmed);
    if (host.isEmpty || isLoopbackHost(host) || isTrustedHost(trimmed)) {
      return false;
    }
    if (isSameSite(currentUrl, trimmed)) return false;
    if (contentBlocked || adBlocked || isBlockedRedirect(trimmed)) return true;

    final lower = trimmed.toLowerCase();
    if (_rotatingAdScriptPattern.hasMatch(lower) ||
        lower.contains('/deliver/js/') ||
        lower.contains('/aclib.js') ||
        lower.contains('?aydfd=') ||
        lower.contains('&aydfd=')) {
      return true;
    }
    return false;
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
  ///
  /// [hasGesture] is nullable because Android does not reliably report it; an
  /// unknown value must never turn a real click into a dead link. [lastTapWasLink]
  /// and [lastTappedHref] come from the page-side passive tap observer and prove
  /// user intent when the platform gesture bit is missing.
  static CreateWindowDecision decideCreateWindow({
    required String targetUrl,
    String? currentUrl,
    required bool inFront,
    required bool? hasGesture,
    required bool contentBlocked,
    required bool adBlocked,
    bool shouldPerformDownload = false,
    String? lastTappedHref,
    bool? lastTapWasLink,
    bool? lastTapWasControl,
    bool lastTappedHrefBlocked = false,
    bool popupBlockingEnabled = true,
  }) {
    if (!inFront) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'background-tab');
    }
    final trimmed = targetUrl.trim();
    final cleanTapped = lastTappedHref?.trim() ?? '';
    final tappedIsHttp = cleanTapped.startsWith('http://') ||
        cleanTapped.startsWith('https://');
    final hasTapEvidence = lastTapWasLink != null || cleanTapped.isNotEmpty;

    // A blank `window.open` is common on Android for legitimate target=_blank
    // links and Register/Apply buttons. Android hands the popup to
    // onCreateWindow before the page navigates, so recover the user's tapped
    // link and route it into the active tab instead of killing the action.
    if (trimmed.isEmpty || trimmed == 'about:blank') {
      if (!tappedIsHttp) {
        // A genuine button/control tap (e.g. an OAuth "Continue with
        // GitHub" button) opens a blank window first and navigates it to
        // the provider afterwards, so there is no href to recover. Mount
        // the real child popup window or the tap dies silently. Evidence-
        // free blank windows (popunders) stay denied.
        if (lastTapWasControl == true) {
          return const CreateWindowDecision(
            CreateWindowActionKind.mountPopupWindow,
            reason: 'blank-window-control-tap',
          );
        }
        return const CreateWindowDecision(
          CreateWindowActionKind.deny,
          reason: 'blank-window',
        );
      }
      if (lastTappedHrefBlocked || isBlockedRedirect(cleanTapped)) {
        return const CreateWindowDecision(
          CreateWindowActionKind.deny,
          reason: 'blocked-popup',
        );
      }
      return CreateWindowDecision(
        CreateWindowActionKind.loadInCurrentTab,
        reason: 'blank-window-tap-target',
        resolvedUrl: cleanTapped,
      );
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      if (hasGesture == false) {
        return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'unrequested-scheme');
      }
      return const CreateWindowDecision(CreateWindowActionKind.launchExternal, reason: 'external-scheme');
    }
    if (isBlockedRedirect(trimmed) || contentBlocked || adBlocked) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'blocked-popup');
    }
    final isJourney = shouldPerformDownload ||
        isDownloadJourneyUrl(trimmed, currentUrl: currentUrl);
    final sameSiteOrMirror = isSameSite(currentUrl, trimmed) ||
        isSameBrandMirror(currentUrl, trimmed);
    final trusted = isTrustedHost(trimmed);
    final matchesTapped = cleanTapped.isNotEmpty &&
        (cleanTapped == trimmed || isSameSite(cleanTapped, trimmed));
    // A button/form-control tap that calls window.open(url) is an intentional
    // auxiliary-window action (OAuth, payment, share): mount the real child
    // popup so the opener page stays alive for closed-polling and
    // postMessage callbacks. Link taps keep the load-in-current-tab routing
    // below, and download journeys stay in-tab regardless of tap shape.
    final isControlTap = lastTapWasControl == true && lastTapWasLink != true;

    if (!popupBlockingEnabled) {
      if (isControlTap && !isJourney) {
        return const CreateWindowDecision(
          CreateWindowActionKind.mountPopupWindow,
          reason: 'control-window-open',
        );
      }
      return CreateWindowDecision(
        CreateWindowActionKind.loadInCurrentTab,
        reason: 'popup-blocking-disabled',
        resolvedUrl: trimmed,
      );
    }

    // Deny only a genuinely unrequested popup. A page-side tap (link, button,
    // form control, or scripted Register/Apply action) is real user intent even
    // when Android reports `hasGesture: false` or omits the flag.
    if (hasGesture == false && !hasTapEvidence && !isJourney && !trusted) {
      return const CreateWindowDecision(CreateWindowActionKind.deny, reason: 'no-user-gesture');
    }

    // Block parasitic cross-origin popups riding on a click to a different
    // link even if their ad domain is unblocked yet. A tap on a button/form
    // control is allowed: legitimate Register/Apply actions open cross-site
    // windows even when a surrounding link supplied stale href metadata.
    if (cleanTapped.isNotEmpty &&
        !matchesTapped &&
        !sameSiteOrMirror &&
        !isJourney &&
        !trusted &&
        lastTapWasControl != true) {
      return const CreateWindowDecision(
        CreateWindowActionKind.deny,
        reason: 'unmatched-popup-hijack',
      );
    }

    if (isControlTap && !isJourney) {
      return const CreateWindowDecision(
        CreateWindowActionKind.mountPopupWindow,
        reason: 'control-window-open',
      );
    }

    // Load all legitimate link navigations in the active tab instead of
    // opening extra browser tabs on every tap.
    return CreateWindowDecision(
      CreateWindowActionKind.loadInCurrentTab,
      reason: isJourney ? 'download-or-mirror-journey' : 'load-link-in-current-tab',
      resolvedUrl: trimmed,
    );
  }

  /// Passive tap observer injected on every page, including trusted sites
  /// where the full navigation guard deliberately stays out of the way.
  ///
  /// Android frequently delivers a target=_blank link to `onCreateWindow`
  /// as `about:blank` with no usable URL. Recording the actual tapped anchor
  /// lets [decideCreateWindow] recover and load the intended link in the
  /// active tab. The observer never cancels or delays navigation.
  static String buildTapObserverScript() => '''
(function(){
  if (window.__makawTapObserver) return;
  window.__makawTapObserver = true;
  function _host(raw) {
    try { return new URL(raw, window.location.href).hostname.toLowerCase(); }
    catch(e) { return ''; }
  }
  function _isControl(target) {
    try {
      return !!(target && target.closest &&
        target.closest('button, input[type="submit"], input[type="button"], [role="button"], form'));
    } catch(e) { return false; }
  }
  function _record(e) {
    try {
      if (e && e.isTrusted === false) return;
      var el = e.target && e.target.closest ? e.target.closest('a[href]') : null;
      var control = _isControl(e.target);
      if (!el) {
        window.__makawLastTap = {
          ts: Date.now(), href: '', host: '', isLink: false, control: control
        };
        return;
      }
      var raw = (el.getAttribute('href') || '').trim();
      var target = (el.getAttribute('target') || '').trim().toLowerCase();
      var navigable = raw.length > 0 && raw.charAt(0) !== '#' &&
          raw.toLowerCase().indexOf('javascript:') !== 0;
      var href = navigable ? (el.href || raw) : '';
      window.__makawLastTap = {
        ts: Date.now(),
        href: href,
        host: href ? _host(href) : '',
        isLink: navigable && (!target || target === '_self' || target === '_blank'),
        control: control
      };
    } catch(e) {}
  }
  window.addEventListener('pointerdown', _record, {capture: true, passive: true});
  window.addEventListener('click', _record, {capture: true, passive: true});
})();
''';

  /// Clean, non-blocking `AT_DOCUMENT_START` navigation guard script.
  ///
  /// - Never calls `preventDefault()` or `stopPropagation()` on user clicks
  ///   (so first-tap links and scripted buttons always fire immediately).
  /// - Passively observes clicks on regular same-tab `<a href>` links and
  ///   squashes parasitic piggyback `window.open(...)` calls triggered during
  ///   that same click (the exact dual-action popup hijack pattern).
  /// - Blocks `location.replace` / `location.assign` / `window.open` only when
  ///   the target **hostname** matches a known spam/popup network.
  static String buildNavigationGuardScript({
    bool blockPopups = true,
    bool blockTabnabbing = true,
    bool blockClickjacking = true,
  }) =>
      '''
(function(){
  var MAKAW_BLOCK_POPUPS = $blockPopups;
  var MAKAW_BLOCK_TABNABBING = $blockTabnabbing;
  var MAKAW_BLOCK_CLICKJACKING = $blockClickjacking;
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
      'doubleclick','isatissalaam','alwingulla','1xbet','bet9ja','betway','bet365',
      'crudychello'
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

    function _sameSiteHost(a, b) {
      if (!a || !b) return false;
      return a === b || a.endsWith('.' + b) || b.endsWith('.' + a);
    }

    function _isControlTarget(target) {
      try {
        return !!(target && target.closest &&
          target.closest('button, input[type="submit"], input[type="button"], [role="button"], a[onclick], form'));
      } catch(e) {
        return false;
      }
    }

    // Passive tap observer: records the user's actual tap target so parasitic
    // cross-origin popups (window.open / detached target=_blank / onCreateWindow)
    // can be rejected without blocking or delaying real same-tab navigations.
    var _lastSameTabClick = null;
    var _lastUserTap = null;
    function _recordUserTap(e) {
      try {
        var el = e.target && e.target.closest ? e.target.closest('a[href]') : null;
        var control = _isControlTarget(e.target);
        if (!el) {
          _lastSameTabClick = null;
          _lastUserTap = { ts: Date.now(), href: '', host: '', isLink: false, control: control };
          window.__makawLastTap = _lastUserTap;
          return;
        }
        var rawHref = (el.getAttribute('href') || '').trim();
        var tgt = (el.getAttribute('target') || '').trim().toLowerCase();
        // Anchor-as-button ("Register Now" style): javascript: href or an
        // onclick handler is a deliberate control action, not a plain link.
        if (!control && (el.hasAttribute('onclick') ||
            rawHref.toLowerCase().indexOf('javascript:') === 0)) {
          control = true;
        }
        var isNavigable = rawHref.length > 0 &&
            rawHref.charAt(0) !== '#' &&
            rawHref.toLowerCase().indexOf('javascript:') !== 0;
        var absHref = isNavigable ? (el.href || rawHref) : '';
        var linkHost = absHref ? _extractHost(absHref) : '';
        _lastUserTap = {
          ts: Date.now(),
          href: absHref,
          host: linkHost,
          isLink: isNavigable,
          control: control
        };
        window.__makawLastTap = _lastUserTap;
        if (isNavigable && (!tgt || tgt === '_self')) {
          _lastSameTabClick = { ts: Date.now(), href: absHref };
          if (MAKAW_BLOCK_POPUPS || MAKAW_BLOCK_TABNABBING) {
            _scheduleSuppressedNavCheck(e, absHref, el);
          }
        } else {
          _lastSameTabClick = null;
        }
      } catch(err) {}
    }
    // Window capture, not document: popunder scripts that halt event
    // propagation at window capture on pointerdown would otherwise starve
    // a document listener entirely (verified with a fixture). Same-node
    // listeners still run afterwards, so recording survives.
    window.addEventListener('pointerdown', _recordUserTap, { capture: true, passive: true });
    window.addEventListener('click', _recordUserTap, { capture: true, passive: true });

    // Popunder scripts cancel the anchor's default navigation, open their ad,
    // and only re-navigate to the tapped link if the popup succeeded. When we
    // block that popup, the tap would otherwise die (toast, no navigation).
    // Complete the user's intended same-tab navigation instead — but only if
    // nothing has navigated yet, so healthy links and SPA routes are untouched.
    var _completionTimer = null;
    var _lastInterferenceTs = 0;

    // Last-resort completion: some popunder scripts cancel the anchor's
    // default action without ever calling the (wrapped) window.open — e.g.
    // a captured reference or an iframe popunder — so no block event fires.
    // If this tap's default action ended up cancelled and the page never
    // moved, the tap was hijacked: complete it. SPA handlers that push a
    // new URL are safe (location changed); JS-driven lightbox/gallery
    // anchors are excluded. Only same-tab navigable anchors qualify.
    function _scheduleSuppressedNavCheck(ev, href, el) {
      if (!ev || !href) return;
      var from = '';
      try { from = window.location.href; } catch(err) { return; }
      if (!from || href === from) return;
      try {
        var rawCls = el && el.className;
        var cls = (rawCls && rawCls.baseVal !== undefined) ? rawCls.baseVal : (rawCls || '');
        var rel = el && el.getAttribute ? (el.getAttribute('rel') || '') : '';
        if (cls.indexOf('lightbox') >= 0 || rel.indexOf('lightbox') >= 0) return;
        var pth = href.split('?')[0].toLowerCase();
        if (/\\.(png|jpe?g|gif|webp|svg|bmp|avif)\$/.test(pth)) return;
      } catch(err) {}
      setTimeout(function() {
        try {
          var prevented = false;
          try { prevented = !!ev.defaultPrevented; } catch(err) {}
          var interfered = (Date.now() - _lastInterferenceTs) < 1500;
          if ((prevented || interfered) &&
              window.location.href === from && href !== from) {
            window.location.href = href;
          }
        } catch(err) {}
      }, 900);
    }

    function _completeSuppressedNav(href) {
      if (!href) return;
      var from = '';
      try { from = window.location.href; } catch(e) { return; }
      if (!from || href === from) return;
      if (_completionTimer) clearTimeout(_completionTimer);
      _completionTimer = setTimeout(function() {
        try {
          if (window.location.href === from && href !== from) {
            window.location.href = href;
          }
        } catch(e) {}
      }, 500);
    }

    var origReplace = window.location.replace.bind(window.location);
    var origAssign = window.location.assign.bind(window.location);
    window.location.replace = function(url) {
      if (_isBadRedirectHost(url)) return;
      // Tabnabbing: a hidden tab must never navigate itself (phishing swap).
      if (MAKAW_BLOCK_TABNABBING && document.hidden) { _notifyPopup(url); return; }
      origReplace(url);
    };
    window.location.assign = function(url) {
      if (_isBadRedirectHost(url)) return;
      if (MAKAW_BLOCK_TABNABBING && document.hidden) { _notifyPopup(url); return; }
      origAssign(url);
    };
    if (MAKAW_BLOCK_TABNABBING && window.history &&
        window.history.pushState && window.history.replaceState) {
      var origPushState = window.history.pushState.bind(window.history);
      var origReplaceState = window.history.replaceState.bind(window.history);
      window.history.pushState = function(state, title, url) {
        if (document.hidden) { _notifyPopup(url || ''); return; }
        return origPushState(state, title, url);
      };
      window.history.replaceState = function(state, title, url) {
        if (document.hidden) { _notifyPopup(url || ''); return; }
        return origReplaceState(state, title, url);
      };
    }

    function _notifyPopup(url) {
      _lastInterferenceTs = Date.now();
      try {
        if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
          window.flutter_inappwebview.callHandler('popupBlocked', url || '');
        }
      } catch(e) {}
    }

    var origOpen = window.open.bind(window);
    window.open = function(url, target, features) {
      // Popunder scripts often delay their popup past the 400ms tap window
      // (pointerup handlers, timers). Remember the same-tab tap longer for
      // completion purposes: if we block any piggyback popup while that tap
      // still has not navigated, complete the tap's own navigation. The
      // completion itself re-checks that the page URL never changed.
      var sameTabHref = (_lastSameTabClick && (Date.now() - _lastSameTabClick.ts) < 2500)
        ? _lastSameTabClick.href : '';
      if (_isBadRedirectHost(url)) {
        _notifyPopup(url);
        _completeSuppressedNav(sameTabHref);
        return null;
      }
      if (!MAKAW_BLOCK_POPUPS && !MAKAW_BLOCK_TABNABBING) {
        return origOpen(url, target, features);
      }
      var resolved = '';
      try { resolved = url ? new URL(url, window.location.href).href : ''; } catch(err) {}
      var openHost = resolved ? _extractHost(resolved) : '';
      var curHost = (window.location.hostname || '').toLowerCase();
      if (MAKAW_BLOCK_POPUPS &&
          _lastSameTabClick && (Date.now() - _lastSameTabClick.ts) < 400) {
        if (!resolved || resolved === 'about:blank' || resolved !== _lastSameTabClick.href) {
          _notifyPopup(resolved);
          _completeSuppressedNav(sameTabHref);
          return null;
        }
      }
      if (MAKAW_BLOCK_POPUPS && _lastUserTap && (Date.now() - _lastUserTap.ts) < 900) {
        // A visible button, submit control, or form action is an intentional
        // Register/Apply/Continue popup, not a clickjacked link.
        if (!_lastUserTap.isLink && !_lastUserTap.control && openHost &&
            !_sameSiteHost(openHost, curHost)) {
          _notifyPopup(resolved);
          return null;
        }
        if (_lastUserTap.isLink && _lastUserTap.href && resolved &&
            resolved !== _lastUserTap.href && openHost &&
            !_sameSiteHost(openHost, _lastUserTap.host) &&
            !_sameSiteHost(openHost, curHost)) {
          _notifyPopup(resolved);
          _completeSuppressedNav(sameTabHref);
          return null;
        }
      }
      var evt = window.event;
      if ((!evt || evt.isTrusted === false) && (!url || url === 'about:blank')) {
        return null;
      }
      return origOpen(url, target, features);
    };

    // Guard synthetic detached <a target="_blank">.click() popunders.
    if (MAKAW_BLOCK_TABNABBING) {
      var origAnchorClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function() {
        try {
          var tgt = (this.getAttribute('target') || '').toLowerCase();
          var href = this.href || '';
          var h = _extractHost(href);
          var curH = (window.location.hostname || '').toLowerCase();
          if (_isBadRedirectHost(href) || (tgt === '_blank' && !this.isConnected && h && !_sameSiteHost(h, curH))) {
            _notifyPopup(href);
            return;
          }
        } catch(e) {}
        return origAnchorClick.apply(this, arguments);
      };
    }

    // Neutralize invisible full-screen clickjack overlays, cross-origin iframe
    // blockers, and max-z-index injected overlays without touching real dialogs,
    // consent banners, captchas, or active video playback.
    function _isTrustedOverlayHost(h) {
      if (!h) return false;
      var allow = ['youtube.com','vimeo.com','cloudflare.com',
        'challenges.cloudflare.com','hcaptcha.com','recaptcha.net','google.com'];
      for (var i = 0; i < allow.length; i++) {
        if (h === allow[i] || h.endsWith('.' + allow[i])) return true;
      }
      return false;
    }

    function _looksLegitDialog(el) {
      try {
        if (el.querySelector && el.querySelector('input[type="password"]')) return true;
        var txt = (el.innerText || '').toLowerCase();
        if (txt.indexOf('cookie') >= 0 || txt.indexOf('consent') >= 0 ||
            txt.indexOf('privacy') >= 0 || txt.indexOf('verify you are human') >= 0 ||
            txt.indexOf('captcha') >= 0) {
          return true;
        }
      } catch(e) {}
      return false;
    }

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
        var removedAny = false;
        var children = root.children;
        for (var i = 0; i < children.length; i++) {
          var el = children[i];
          var tag = el.tagName;
          if (tag !== 'DIV' && tag !== 'IFRAME' && tag !== 'A' && tag !== 'SECTION') continue;
          var style = window.getComputedStyle(el);
          if (style.display === 'none' || style.visibility === 'hidden') continue;
          if (style.position === 'fixed' || style.position === 'absolute') {
            var z = parseInt(style.zIndex, 10);
            if (isNaN(z) || z <= 999) continue;
            var rect = el.getBoundingClientRect();
            if (tag === 'IFRAME' && rect.width >= w * 0.6 && rect.height >= h * 0.6) {
              var srcHost = _extractHost(el.getAttribute('src') || '');
              if (!srcHost || (!(_isTrustedOverlayHost(srcHost)) && srcHost !== (window.location.hostname || '').toLowerCase())) {
                el.style.setProperty('display', 'none', 'important');
                removedAny = true;
                continue;
              }
            }
            if (rect.width >= w * 0.75 && rect.height >= h * 0.75) {
              var op = parseFloat(style.opacity);
              var bg = style.backgroundColor;
              var isTransparentTrap = op < 0.15 || bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)';
              var isMaxZScreenBlocker = (style.position === 'fixed' && z >= 2147483600 && !_looksLegitDialog(el));
              if (isTransparentTrap || isMaxZScreenBlocker) {
                el.style.setProperty('display', 'none', 'important');
                removedAny = true;
              }
            }
          }
        }
        if (removedAny && root.style && root.style.overflow === 'hidden') {
          root.style.overflow = '';
        }
      } catch(e) {}
    }

    var _sweepPending = false;
    function _scheduleSweep() {
      if (_sweepPending) return;
      _sweepPending = true;
      setTimeout(function() {
        _sweepPending = false;
        removeClickjackOverlays();
      }, 60);
    }

    if (MAKAW_BLOCK_CLICKJACKING) {
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', function() {
          removeClickjackOverlays();
          try {
            if (document.body && typeof MutationObserver !== 'undefined') {
              new MutationObserver(_scheduleSweep).observe(document.body, { childList: true });
            }
          } catch(e) {}
        });
      } else {
        setTimeout(removeClickjackOverlays, 250);
        try {
          if (document.body && typeof MutationObserver !== 'undefined') {
            new MutationObserver(_scheduleSweep).observe(document.body, { childList: true });
          }
        } catch(e) {}
      }
      if (window._makawTapjackTimer) clearInterval(window._makawTapjackTimer);
      window._makawTapjackTimer = setInterval(removeClickjackOverlays, 6000);
    }
  } catch(e) {}
})();
''';
}
