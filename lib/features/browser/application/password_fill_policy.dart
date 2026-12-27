import 'dart:convert';

/// Pure-Dart security policy for user-initiated, origin-bound credential fill
/// and saving (`PV1`). Zero Flutter UI dependencies.
enum SaveLoginOfferKind { none, save, update }

class PasswordFillPolicy {
  PasswordFillPolicy._();

  /// Returns `true` only for verified `https://` URLs with a non-empty host.
  static bool isEligibleHttpsOrigin(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    return uri.host.trim().isNotEmpty;
  }

  /// Extracts a canonical lowercased host (preserving subdomains, stripping
  /// optional leading `www.`) from an HTTPS URL, or `null` if ineligible.
  static String? canonicalOriginHost(String url) {
    if (!isEligibleHttpsOrigin(url)) return null;
    return _stripWww(_normalizeHostOnly(Uri.parse(url.trim()).host));
  }

  /// Extracts a comparable host from a stored password `url` or `domain`.
  ///
  /// Accepts full URLs (any scheme with a host), scheme-less hosts, hosts with
  /// ports/paths/userinfo, and trailing-dot hosts. This keeps imported rows
  /// from older browsers usable even when their stored URL is `http://...`,
  /// carries a port, or lists only the bare domain.
  static String? normalizeStoredHost(String domainOrUrl) {
    final raw = domainOrUrl.trim();
    if (raw.isEmpty || raw.contains(RegExp(r'\s'))) return null;
    final lowerRaw = raw.toLowerCase();
    if (lowerRaw.startsWith('javascript:') ||
        lowerRaw.startsWith('data:') ||
        lowerRaw.startsWith('about:')) {
      return null;
    }
    final host = _normalizeHostOnly(raw);
    if (host.isEmpty) return null;
    return _stripWww(host);
  }

  /// The host a stored entry will be matched against, preferring its URL and
  /// falling back to its recorded domain.
  static String? storedHostForEntry({
    required String entryUrl,
    required String entryDomain,
  }) {
    final fromUrl = entryUrl.trim().isNotEmpty
        ? normalizeStoredHost(entryUrl)
        : null;
    return fromUrl ?? normalizeStoredHost(entryDomain);
  }

  /// Normalizes a URL or bare host into a comparable lowercase host. Unlike
  /// [canonicalOriginHost], this does not require HTTPS, so it can be used for
  /// the host part of stored entries and cross-checking reported frame URLs.
  static String _normalizeHostOnly(String hostOrUrl) {
    var raw = hostOrUrl.trim();
    if (raw.isEmpty) return '';
    if (raw.contains('://')) {
      final uri = Uri.tryParse(raw);
      if (uri != null && uri.host.trim().isNotEmpty) {
        raw = uri.host;
      }
    }
    var authority = raw;
    final slash = authority.indexOf('/');
    if (slash >= 0) authority = authority.substring(0, slash);
    final at = authority.lastIndexOf('@');
    if (at >= 0) authority = authority.substring(at + 1);
    final question = authority.indexOf('?');
    if (question >= 0) authority = authority.substring(0, question);
    final hash = authority.indexOf('#');
    if (hash >= 0) authority = authority.substring(0, hash);
    authority = authority.trim();
    if (authority.startsWith('[')) {
      final end = authority.indexOf(']');
      if (end > 1) return authority.substring(1, end).toLowerCase();
    }
    final colon = authority.indexOf(':');
    if (colon >= 0) authority = authority.substring(0, colon);
    authority = authority.trim().toLowerCase();
    while (authority.endsWith('.')) {
      authority = authority.substring(0, authority.length - 1);
    }
    return authority;
  }

  static bool _isIpOrLocalHost(String host) {
    if (host == 'localhost' || host.contains(':')) return true;
    final parts = host.split('.');
    if (parts.length != 4) return false;
    return parts.every((p) {
      final n = int.tryParse(p);
      return n != null && n >= 0 && n <= 255 && p.length <= 3;
    });
  }

  static const _multiLabelPublicSuffixes = <String>{
    'ac.uk',
    'co.uk',
    'gov.uk',
    'org.uk',
    'com.au',
    'net.au',
    'org.au',
    'co.nz',
    'com.br',
    'com.cn',
    'com.hk',
    'com.jp',
    'co.jp',
    'or.jp',
    'ne.jp',
    'ac.jp',
    'go.jp',
    'com.kr',
    'co.kr',
    'com.mx',
    'com.ar',
    'com.pl',
    'co.za',
    'com.sg',
    'com.my',
    'com.ph',
    'com.vn',
    'com.tw',
    'com.tr',
    'co.in',
    'com.pk',
    'com.bd',
    'com.ng',
  };

  static const _servicePublicSuffixes = <String>{
    'github.io',
    'gitlab.io',
    'appspot.com',
    'firebaseapp.com',
    'web.app',
    'netlify.app',
    'vercel.app',
    'pages.dev',
    'workers.dev',
    'r2.dev',
    'blogspot.com',
    'wordpress.com',
    'herokuapp.com',
    'glitch.me',
    'replit.dev',
    'deno.dev',
    'fly.dev',
    's3.amazonaws.com',
  };

  static bool _isKnownPublicSuffix(String host) =>
      _multiLabelPublicSuffixes.contains(host) ||
      _servicePublicSuffixes.contains(host);

  /// Best-effort registrable domain (eTLD+1) for [host]. Handles the common
  /// multi-label public suffixes and hosted-service suffixes above; unknown
  /// suffixes fall back to the last two labels. IPs/local hosts are returned
  /// unchanged, and a bare public suffix returns itself so unrelated tenants
  /// never collide (for example `github.io` vs `evil.github.io`).
  static String registrableDomain(String host) {
    final normalized = _stripWww(_normalizeHostOnly(host));
    if (normalized.isEmpty || _isIpOrLocalHost(normalized)) return normalized;
    final labels = normalized.split('.').where((s) => s.isNotEmpty).toList();
    if (labels.length <= 2) return normalized;
    if (_isKnownPublicSuffix(normalized)) return normalized;

    String? bestSuffix;
    var bestSuffixLabels = 0;
    for (final suffix in {..._multiLabelPublicSuffixes, ..._servicePublicSuffixes}) {
      if (normalized == suffix || normalized.endsWith('.$suffix')) {
        final count = suffix.split('.').length;
        if (count > bestSuffixLabels) {
          bestSuffix = suffix;
          bestSuffixLabels = count;
        }
      }
    }
    if (bestSuffix != null) {
      final keep = bestSuffixLabels + 1;
      return labels.length <= keep
          ? normalized
          : labels.sublist(labels.length - keep).join('.');
    }
    return labels.sublist(labels.length - 2).join('.');
  }

  /// True when two URLs/hosts belong to the same registrable site. Used to
  /// accept focus reports from same-site SPA routes while still rejecting a
  /// page that spoofs an unrelated origin.
  static bool hostsRelated(String a, String b) {
    final hostA = _stripWww(_normalizeHostOnly(a));
    final hostB = _stripWww(_normalizeHostOnly(b));
    if (hostA.isEmpty || hostB.isEmpty) return false;
    if (hostA == hostB) return true;
    if (_isKnownPublicSuffix(hostA) || _isKnownPublicSuffix(hostB)) {
      return false;
    }
    final domainA = registrableDomain(hostA);
    final domainB = registrableDomain(hostB);
    return domainA.isNotEmpty && domainA == domainB;
  }

  /// Exact-host match: the strictest credential binding.
  static bool matchesExactOrigin({
    required String entryUrl,
    required String entryDomain,
    required String pageUrl,
  }) {
    final pageHost = canonicalOriginHost(pageUrl);
    if (pageHost == null) return false;
    final storedHost = storedHostForEntry(
      entryUrl: entryUrl,
      entryDomain: entryDomain,
    );
    return storedHost != null && storedHost == pageHost;
  }

  /// Verified-HTTPS match used by the credential picker. Exact hosts match
  /// first; entries saved for the same registrable domain (for example a
  /// credential stored for `uopeople.edu` while the login form runs on
  /// `my.uopeople.edu`, or `google.com` vs `accounts.google.com`) are also
  /// offered, because the user must still tap the entry and the picker labels
  /// the saved host. Spoofs such as `github.com.evil.com`, `evil-github.com`,
  /// unrelated tenants under a public suffix, and plain HTTP pages never match.
  static bool matchesVerifiedOrigin({
    required String entryUrl,
    required String entryDomain,
    required String pageUrl,
  }) {
    final pageHost = canonicalOriginHost(pageUrl);
    if (pageHost == null) return false;
    final storedHost = storedHostForEntry(
      entryUrl: entryUrl,
      entryDomain: entryDomain,
    );
    if (storedHost == null || storedHost.isEmpty) return false;
    if (storedHost == pageHost) return true;
    return hostsRelated(storedHost, pageHost);
  }

  /// Passive observer that tells the host when the user focuses a visible
  /// password or likely username field. It never reads or fills values; the
  /// host verifies the current HTTPS origin again before showing credentials.
  /// Focus is resolved through the composed event path so shadow-DOM inputs
  /// are seen, and same-origin frames are attached so embedded login forms in
  /// first-party iframes are covered. Cross-origin frames cannot be observed
  /// from the top document and are deliberately ignored for security.
  static String buildPasswordFocusObserverScript() => '''
(function () {
  if (window.__makawPasswordFocusObserver) return;
  window.__makawPasswordFocusObserver = true;
  var lastNotify = 0;
  var attachTimer = null;
  function viewOf(el) {
    try { return el && el.ownerDocument && el.ownerDocument.defaultView ? el.ownerDocument.defaultView : window; } catch (_) { return window; }
  }
  function tagOf(el) {
    try { return el && el.tagName ? el.tagName.toLowerCase() : ''; } catch (_) { return ''; }
  }
  function fieldFromEvent(e) {
    try {
      if (e && e.composedPath) {
        var path = e.composedPath();
        for (var i = 0; i < path.length; i++) {
          var node = path[i];
          if (node && node.tagName) {
            var t = node.tagName.toLowerCase();
            if (t === 'input' || t === 'textarea') return node;
          }
        }
      }
    } catch (_) {}
    return e ? e.target : null;
  }
  function isVisible(el) {
    try {
      if (!el || el.disabled || el.readOnly) return false;
      var view = viewOf(el);
      var style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
      var r = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
      return !r || (r.width > 0 && r.height > 0);
    } catch (_) { return false; }
  }
  function hintsOf(el) {
    try {
      var parts = [
        el.getAttribute('autocomplete') || '',
        el.getAttribute('name') || '',
        el.getAttribute('id') || '',
        el.getAttribute('placeholder') || '',
        el.getAttribute('aria-label') || ''
      ];
      try {
        if (el.labels) {
          for (var i = 0; i < el.labels.length; i++) parts.push(el.labels[i].textContent || '');
        }
      } catch (_) {}
      try {
        var labelledBy = el.getAttribute('aria-labelledby');
        if (labelledBy && el.ownerDocument) {
          var ids = labelledBy.split(/\s+/);
          for (var i = 0; i < ids.length; i++) {
            var node = el.ownerDocument.getElementById(ids[i]);
            if (node) parts.push(node.textContent || '');
          }
        }
      } catch (_) {}
      return parts.join(' ').toLowerCase();
    } catch (_) { return ''; }
  }
  function typeOf(el) {
    try { return ((el.type || el.getAttribute('type') || '') + '').toLowerCase(); } catch (_) { return ''; }
  }
  function autocompleteOf(el) {
    try { return (el.getAttribute('autocomplete') || '').toLowerCase(); } catch (_) { return ''; }
  }
  function isPasswordField(el) {
    try {
      if (tagOf(el) !== 'input') return false;
      var ac = autocompleteOf(el);
      if (typeOf(el) !== 'password' && ac.indexOf('current-password') < 0 && ac.indexOf('new-password') < 0) return false;
      return isVisible(el);
    } catch (_) { return false; }
  }
  function isUsernameField(el) {
    try {
      if (tagOf(el) !== 'input') return false;
      var t = typeOf(el);
      if (t === 'password' || t === 'hidden' || t === 'search' || t === 'submit' || t === 'button' || t === 'checkbox' || t === 'radio' || t === 'file') return false;
      var ac = autocompleteOf(el);
      var hints = hintsOf(el);
      if (hints.indexOf('search') >= 0 || hints.indexOf('query') >= 0) return false;
      var explicit = ac.indexOf('username') >= 0 || ac.indexOf('email') >= 0 || t === 'email' || t === 'tel';
      var hinted = hints.indexOf('user') >= 0 || hints.indexOf('email') >= 0 || hints.indexOf('e-mail') >= 0 ||
        hints.indexOf('login') >= 0 || hints.indexOf('account') >= 0 || hints.indexOf('phone') >= 0 || hints.indexOf('mobile') >= 0;
      if (!explicit && !hinted) return false;
      if (!el.form && ac.indexOf('username') < 0 && ac.indexOf('email') < 0 && t !== 'email') return false;
      return isVisible(el);
    } catch (_) { return false; }
  }
  function kindFor(el) {
    if (isPasswordField(el)) return 'password';
    if (isUsernameField(el)) return 'username';
    return '';
  }
  function notify(kind) {
    try {
      var now = Date.now();
      if (now - lastNotify < 1200) return;
      lastNotify = now;
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        window.flutter_inappwebview.callHandler('MakawPasswordFieldFocused', {
          url: window.location.href, kind: kind, ts: now
        });
      }
    } catch (_) {}
  }
  function handle(e) {
    var kind = kindFor(fieldFromEvent(e));
    if (kind) setTimeout(function () { notify(kind); }, e && e.type === 'pointerdown' ? 260 : 120);
  }
  function attachDocument(doc) {
    try {
      if (!doc || doc.__makawPasswordAttached) return;
      doc.__makawPasswordAttached = true;
      doc.addEventListener('focusin', handle, true);
      doc.addEventListener('pointerdown', handle, true);
    } catch (_) {}
  }
  function attachAll() {
    var seen = [];
    function scan(win, depth) {
      if (!win || depth > 5 || seen.indexOf(win) >= 0) return;
      seen.push(win);
      try { attachDocument(win.document); } catch (_) { return; }
      try {
        for (var i = 0; i < win.frames.length; i++) scan(win.frames[i], depth + 1);
      } catch (_) {}
    }
    scan(window, 0);
  }
  function scheduleAttachAll() {
    if (attachTimer) return;
    attachTimer = setTimeout(function () {
      attachTimer = null;
      attachAll();
      // SPA late autofocus: a field focused before we attached (or by a
      // post-render effect) never fires focusin for us — re-check the
      // active element whenever the DOM mutates.
      try {
        var kind = kindFor(document.activeElement);
        if (kind) notify(kind);
      } catch (_) {}
    }, 250);
  }
  attachAll();
  try {
    if (document.documentElement) {
      new MutationObserver(scheduleAttachAll).observe(document.documentElement, { childList: true, subtree: true });
    }
  } catch (_) {}
  setTimeout(function () {
    try {
      var kind = kindFor(document.activeElement);
      if (kind) notify(kind);
    } catch (_) {}
  }, 800);
})();
''';

  /// Chrome-style save/update decision for a typed login pair.
  /// [savedPasswordForUsername] is the stored password for the same host
  /// and username, or `null` when no such entry exists.
  static SaveLoginOfferKind decideSaveOffer({
    required bool neverSave,
    required String username,
    required String password,
    required String? savedPasswordForUsername,
  }) {
    if (neverSave || username.trim().isEmpty || password.isEmpty) {
      return SaveLoginOfferKind.none;
    }
    if (savedPasswordForUsername == null) return SaveLoginOfferKind.save;
    if (savedPasswordForUsername == password) return SaveLoginOfferKind.none;
    return SaveLoginOfferKind.update;
  }

  /// Passive submit observer for the Chrome-style save bar. It reports only
  /// that a form containing a non-empty password field was submitted; field
  /// values never leave the page. The host reads the typed pair exactly
  /// once, at submit time, and only offers to save it in memory.
  static String buildLoginSubmitObserverScript() => '''
(function () {
  if (window.__makawLoginSubmitObserver) return;
  window.__makawLoginSubmitObserver = true;
  var lastNotify = 0;
  var attachTimer = null;
  function notify() {
    try {
      var now = Date.now();
      if (now - lastNotify < 1500) return;
      lastNotify = now;
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        window.flutter_inappwebview.callHandler('MakawLoginSubmitted', {
          url: window.location.href, ts: now
        });
      }
    } catch (_) {}
  }
  function hasFilledPasswordField(root) {
    try {
      if (!root || !root.querySelectorAll) return false;
      var fields = root.querySelectorAll('input');
      for (var i = 0; i < fields.length; i++) {
        var el = fields[i];
        var t = ((el.type || '') + '').toLowerCase();
        var ac = ((el.getAttribute && el.getAttribute('autocomplete')) || '').toLowerCase();
        if (t === 'password' || ac.indexOf('current-password') >= 0) {
          if (el.value && el.value.length > 0) return true;
        }
      }
    } catch (_) {}
    return false;
  }
  function isSubmitControl(el) {
    try {
      if (!el || !el.closest) return false;
      var control = el.closest('button, input[type="submit"], input[type="button"], [role="button"]');
      if (!control) return false;
      var t = ((control.getAttribute && control.getAttribute('type')) || '').toLowerCase();
      if (t === 'button' && control.tagName && control.tagName.toLowerCase() === 'input') return false;
      return true;
    } catch (_) { return false; }
  }
  function onSubmit(e) {
    var form = e && e.target ? e.target : null;
    if (form && hasFilledPasswordField(form)) {
      setTimeout(notify, 60);
    }
  }
  function onClick(e) {
    try {
      var target = e ? e.target : null;
      if (!target || !target.closest || !isSubmitControl(target)) return;
      var form = target.closest('form');
      if (form && hasFilledPasswordField(form)) {
        setTimeout(notify, 60);
      }
    } catch (_) {}
  }
  function attachDocument(doc) {
    try {
      if (!doc || doc.__makawLoginSubmitAttached) return;
      doc.__makawLoginSubmitAttached = true;
      doc.addEventListener('submit', onSubmit, true);
      doc.addEventListener('click', onClick, true);
    } catch (_) {}
  }
  function attachAll() {
    var seen = [];
    function scan(win, depth) {
      if (!win || depth > 5 || seen.indexOf(win) >= 0) return;
      seen.push(win);
      try { attachDocument(win.document); } catch (_) { return; }
      try {
        for (var i = 0; i < win.frames.length; i++) scan(win.frames[i], depth + 1);
      } catch (_) {}
    }
    scan(window, 0);
  }
  function scheduleAttachAll() {
    if (attachTimer) return;
    attachTimer = setTimeout(function () { attachTimer = null; attachAll(); }, 250);
  }
  attachAll();
  try {
    if (document.documentElement) {
      new MutationObserver(scheduleAttachAll).observe(document.documentElement, { childList: true, subtree: true });
    }
  } catch (_) {}
})();
''';

  /// Shared page-side field finder used by the user-initiated fill and read
  /// scripts. It searches the top document, same-origin frames, and shadow
  /// roots, then scores username candidates by autocomplete/type/hints and by
  /// proximity to the password field in the same form. Search and OTP-like
  /// fields are penalized so the filler does not dump credentials into the
  /// first visible text box on complex pages.
  static const String _loginFieldFinderJs = r'''
function __makawViewOf(el) {
  try { return el && el.ownerDocument && el.ownerDocument.defaultView ? el.ownerDocument.defaultView : window; } catch (_) { return window; }
}
function __makawTagOf(el) {
  try { return el && el.tagName ? el.tagName.toLowerCase() : ''; } catch (_) { return ''; }
}
function __makawTypeOf(el) {
  try { return ((el && el.type) || (el && el.getAttribute && el.getAttribute('type')) || '').toLowerCase(); } catch (_) { return ''; }
}
function __makawAutocompleteTokens(el) {
  try {
    return ((el.getAttribute && el.getAttribute('autocomplete')) || '').toLowerCase().split(/\s+/).filter(function (s) { return !!s; });
  } catch (_) { return []; }
}
function __makawHints(el) {
  try {
    var parts = [
      el.getAttribute && el.getAttribute('name'),
      el.getAttribute && el.getAttribute('id'),
      el.getAttribute && el.getAttribute('placeholder'),
      el.getAttribute && el.getAttribute('aria-label'),
      el.getAttribute && el.getAttribute('autocomplete')
    ];
    // MUI/React fields often identify themselves only via their visible
    // <label> ("Email Address") or aria-labelledby target — include that
    // text so scoring can recognize username/email fields.
    try {
      if (el.labels) {
        for (var i = 0; i < el.labels.length; i++) parts.push(el.labels[i].textContent || '');
      }
    } catch (_) {}
    try {
      var labelledBy = el.getAttribute && el.getAttribute('aria-labelledby');
      if (labelledBy && el.ownerDocument) {
        var ids = labelledBy.split(/\s+/);
        for (var i = 0; i < ids.length; i++) {
          var node = el.ownerDocument.getElementById(ids[i]);
          if (node) parts.push(node.textContent || '');
        }
      }
    } catch (_) {}
    return parts.join(' ').toLowerCase();
  } catch (_) { return ''; }
}
function __makawIsVisible(el) {
  try {
    if (!el || el.disabled || el.readOnly) return false;
    var t = __makawTypeOf(el);
    if (t === 'hidden' || t === 'submit' || t === 'button' || t === 'checkbox' || t === 'radio' || t === 'file' || t === 'image' || t === 'reset') return false;
    var view = __makawViewOf(el);
    var style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
    if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
    var r = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
    return !r || (r.width > 0 && r.height > 0);
  } catch (_) { return false; }
}
function __makawCollectDocs() {
  var docs = [];
  var seen = [];
  function scan(win, depth) {
    if (!win || depth > 5 || seen.indexOf(win) >= 0) return;
    seen.push(win);
    try { docs.push(win.document); } catch (_) { return; }
    try {
      for (var i = 0; i < win.frames.length; i++) scan(win.frames[i], depth + 1);
    } catch (_) {}
  }
  scan(window, 0);
  return docs;
}
function __makawCollectRoots() {
  var roots = [];
  var seenRoots = [];
  function addRoot(root) {
    if (!root || seenRoots.indexOf(root) >= 0) return;
    seenRoots.push(root);
    roots.push(root);
    try {
      var els = root.querySelectorAll('*');
      for (var i = 0; i < els.length; i++) {
        if (els[i].shadowRoot) addRoot(els[i].shadowRoot);
      }
    } catch (_) {}
  }
  var docs = __makawCollectDocs();
  for (var d = 0; d < docs.length; d++) addRoot(docs[d]);
  return roots;
}
function __makawAllFields() {
  var roots = __makawCollectRoots();
  var out = [];
  for (var r = 0; r < roots.length; r++) {
    try {
      var list = roots[r].querySelectorAll('input, textarea, [contenteditable="true"]');
      for (var i = 0; i < list.length; i++) out.push(list[i]);
    } catch (_) {}
  }
  return out.filter(function (el) { return __makawIsVisible(el); });
}
function __makawIsPasswordCandidate(el) {
  if (__makawTagOf(el) !== 'input') return false;
  var ac = __makawAutocompleteTokens(el);
  return __makawTypeOf(el) === 'password' || ac.indexOf('current-password') >= 0 || ac.indexOf('new-password') >= 0;
}
function __makawIsUserCandidate(el) {
  var tag = __makawTagOf(el);
  var editable = tag === 'input' || tag === 'textarea' || el.isContentEditable || (el.getAttribute && el.getAttribute('contenteditable') === 'true');
  if (!editable) return false;
  if (__makawIsPasswordCandidate(el)) return false;
  var t = __makawTypeOf(el);
  if (t === 'search' || t === 'date' || t === 'month' || t === 'week' || t === 'time' || t === 'range' || t === 'color') return false;
  return true;
}
function __makawScoreUser(el, passEl, fields) {
  var score = 0;
  var ac = __makawAutocompleteTokens(el);
  var hints = __makawHints(el);
  var t = __makawTypeOf(el);
  var tag = __makawTagOf(el);
  if (ac.indexOf('username') >= 0) score += 70;
  if (ac.indexOf('email') >= 0) score += 60;
  if (ac.indexOf('tel') >= 0) score += 35;
  if (t === 'email') score += 45;
  else if (t === 'tel') score += 30;
  else if (t === 'text' || t === '') score += 12;
  else if (t === 'number') score += 2;
  if (tag === 'textarea') score -= 25;
  if (hints.indexOf('user') >= 0) score += 28;
  if (hints.indexOf('email') >= 0 || hints.indexOf('e-mail') >= 0) score += 28;
  if (hints.indexOf('login') >= 0) score += 22;
  if (hints.indexOf('account') >= 0) score += 18;
  if (hints.indexOf('phone') >= 0 || hints.indexOf('mobile') >= 0) score += 14;
  if (hints.indexOf('search') >= 0 || hints.indexOf('query') >= 0) score -= 120;
  if (hints.indexOf('otp') >= 0 || hints.indexOf('code') >= 0 || hints.indexOf('confirm') >= 0 || hints.indexOf('password') >= 0) score -= 80;
  if (passEl) {
    var sameForm = el.form && passEl.form && el.form === passEl.form;
    var sameDoc = el.ownerDocument === passEl.ownerDocument;
    if (sameForm) score += 55;
    else if (sameDoc) score += 10;
    var idx = fields.indexOf(el);
    var passIdx = fields.indexOf(passEl);
    if (idx >= 0 && passIdx >= 0) {
      if (idx < passIdx) score += 35;
      else if (idx > passIdx) score -= 25;
      score -= Math.min(12, Math.abs(passIdx - idx));
    }
  }
  return score;
}
function __makawFindLoginFields() {
  var fields = __makawAllFields();
  var passCandidates = fields.filter(__makawIsPasswordCandidate);
  var passEl = null;
  if (passCandidates.length > 0) {
    passEl = passCandidates[0];
    for (var i = 0; i < passCandidates.length; i++) {
      if (__makawAutocompleteTokens(passCandidates[i]).indexOf('current-password') >= 0) {
        passEl = passCandidates[i];
        break;
      }
    }
  }
  var userEl = null;
  var best = -999999;
  var candidates = fields.filter(__makawIsUserCandidate);
  for (var c = 0; c < candidates.length; c++) {
    var s = __makawScoreUser(candidates[c], passEl, fields);
    if (s > best) { best = s; userEl = candidates[c]; }
  }
  if (userEl) {
    if (passEl && best <= -80) userEl = null;
    if (!passEl && best <= 0) userEl = null;
  }
  return { userEl: userEl, passEl: passEl };
}
function __makawFieldValue(el) {
  try {
    if (!el) return '';
    if (el.isContentEditable || (el.getAttribute && el.getAttribute('contenteditable') === 'true')) {
      return (el.textContent || '').trim();
    }
    return el.value == null ? '' : String(el.value);
  } catch (_) { return ''; }
}
function __makawDispatch(el, val) {
  var view = __makawViewOf(el);
  try {
    var InputCtor = view.InputEvent || view.Event;
    el.dispatchEvent(new InputCtor('input', { bubbles: true, data: val }));
  } catch (_) {
    try { el.dispatchEvent(new view.Event('input', { bubbles: true })); } catch (_) {}
  }
  try { el.dispatchEvent(new view.Event('change', { bubbles: true })); } catch (_) {}
}
function __makawAssignValue(el, val) {
  if (!el) return false;
  try {
    var tag = __makawTagOf(el);
    if (el.isContentEditable || (el.getAttribute && el.getAttribute('contenteditable') === 'true')) {
      try { el.focus({ preventScroll: true }); } catch (_) { try { el.focus(); } catch (_) {} }
      el.textContent = val;
      __makawDispatch(el, val);
      return true;
    }
    // Focus first: MUI/React floating labels, touched/validation state
    // and controlled-input trackers key off focus+input sequences.
    try { el.focus({ preventScroll: true }); } catch (_) { try { el.focus(); } catch (_) {} }
    var view = __makawViewOf(el);
    var proto = null;
    try { proto = tag === 'textarea' ? view.HTMLTextAreaElement.prototype : view.HTMLInputElement.prototype; } catch (_) {}
    var desc = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
    if (desc && desc.set) {
      desc.set.call(el, val);
    } else {
      el.value = val;
    }
    __makawDispatch(el, val);
    return true;
  } catch (_) { return false; }
}
''';

  /// Builds a self-contained IIFE script executed ONLY upon explicit user tap
  /// to populate a visible login form. Leaves zero globals or passive listeners.
  static String buildUserInitiatedFillScript({
    required String username,
    required String password,
  }) {
    final jsUser = jsonEncode(username);
    final jsPass = jsonEncode(password);
    return '''
(function () {
  try {
    var u = $jsUser;
    var p = $jsPass;
    $_loginFieldFinderJs
    var found = __makawFindLoginFields();
    var filledUser = found.userEl ? __makawAssignValue(found.userEl, u) : false;
    var filledPass = found.passEl ? __makawAssignValue(found.passEl, p) : false;
    return {
      filledUsername: filledUser,
      filledPassword: filledPass,
      foundUsername: !!found.userEl,
      foundPassword: !!found.passEl
    };
  } catch (_) {
    return { filledUsername: false, filledPassword: false, foundUsername: false, foundPassword: false };
  }
})();
''';
  }

  /// Builds a script that reads the currently typed login pair from the page.
  /// It runs only when the user explicitly asks Makaw to save details from the
  /// visible form; it is never installed as a passive submit listener.
  static String buildReadCurrentLoginScript() => '''
(function () {
  try {
    $_loginFieldFinderJs
    var found = __makawFindLoginFields();
    return {
      username: found.userEl ? __makawFieldValue(found.userEl) : '',
      password: found.passEl ? __makawFieldValue(found.passEl) : '',
      hasUsername: !!found.userEl,
      hasPassword: !!found.passEl
    };
  } catch (_) {
    return { username: '', password: '', hasUsername: false, hasPassword: false };
  }
})();
''';

  static String _stripWww(String host) =>
      host.startsWith('www.') && host.length > 4 ? host.substring(4) : host;
}
