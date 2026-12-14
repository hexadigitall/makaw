import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class ContentBlockerService {
  static const String prefsKey = 'content_blocker_settings_v1';
  static const String disabledHostsPrefsKey = 'content_blocker_disabled_hosts_v1';

  final Set<String> _disabledHosts = <String>{};

  Set<String> get disabledHosts => Set.unmodifiable(_disabledHosts);

  /// Normalizes a full URL or bare host into a lowercase host without `www.`.
  static String normalizeHost(String urlOrHost) {
    final trimmed = urlOrHost.trim();
    if (trimmed.isEmpty) return '';
    final parsed = Uri.tryParse(
      trimmed.contains('://') ? trimmed : 'https://$trimmed',
    );
    var host = (parsed?.host ?? '').trim().toLowerCase();
    if (host.startsWith('www.')) {
      host = host.substring(4);
    }
    return host;
  }

  /// True when the global Shield is enabled and [url]'s host is not paused.
  bool isShieldEnabledForUrl(String url) {
    if (!enabled) return false;
    final host = normalizeHost(url);
    if (host.isEmpty) return true;
    return !_disabledHosts.contains(host);
  }

  /// Toggles Makaw Shield for [url]'s host, persists the exception list, and
  /// returns whether Shield is now active for that host.
  Future<bool> toggleSiteShield(String url) async {
    final host = normalizeHost(url);
    if (host.isEmpty) return enabled;
    if (_disabledHosts.contains(host)) {
      _disabledHosts.remove(host);
    } else {
      _disabledHosts.add(host);
    }
    await saveDisabledHosts();
    return isShieldEnabledForUrl(url);
  }

  bool enabled = true;
  bool blockAds = true;
  bool blockTrackers = true;
  bool blockAnnoyances = true;
  bool blockCryptominers = true;
  bool blockPhishing = true;
  bool blockDriveByDownloads = true;
  bool blockMalware = true;
  bool blockTypoSquatting = true;
  bool block3rdPartyCookies = false;
  bool blockWebRTC = false;
  bool blockPopups = true;
  bool blockNotifications = true;
  bool blockTabnabbing = true;
  bool blockClickjacking = true;
  bool blockHistoryHijack = true;
  bool blockStickyVideos = true;
  bool preventCls = true;
  bool protectTyposquatting = true;

  Map<String, bool> toMap() => {
        'enabled': enabled,
        'blockAds': blockAds,
        'blockTrackers': blockTrackers,
        'blockAnnoyances': blockAnnoyances,
        'blockCryptominers': blockCryptominers,
        'blockPhishing': blockPhishing,
        'blockDriveByDownloads': blockDriveByDownloads,
        'blockMalware': blockMalware,
        'blockTypoSquatting': blockTypoSquatting,
        'block3rdPartyCookies': block3rdPartyCookies,
        'blockWebRTC': blockWebRTC,
        'blockPopups': blockPopups,
        'blockNotifications': blockNotifications,
        'blockTabnabbing': blockTabnabbing,
        'blockClickjacking': blockClickjacking,
        'blockHistoryHijack': blockHistoryHijack,
        'blockStickyVideos': blockStickyVideos,
        'preventCls': preventCls,
        'protectTyposquatting': protectTyposquatting,
      };

  void applyMap(Map<String, dynamic> m) {
    bool b(String k, bool cur) => m[k] is bool ? m[k] as bool : cur;
    enabled = b('enabled', enabled);
    blockAds = b('blockAds', blockAds);
    blockTrackers = b('blockTrackers', blockTrackers);
    blockAnnoyances = b('blockAnnoyances', blockAnnoyances);
    blockCryptominers = b('blockCryptominers', blockCryptominers);
    blockPhishing = b('blockPhishing', blockPhishing);
    blockDriveByDownloads = b('blockDriveByDownloads', blockDriveByDownloads);
    blockMalware = b('blockMalware', blockMalware);
    blockTypoSquatting = b('blockTypoSquatting', blockTypoSquatting);
    block3rdPartyCookies = b('block3rdPartyCookies', block3rdPartyCookies);
    blockWebRTC = b('blockWebRTC', blockWebRTC);
    blockPopups = b('blockPopups', blockPopups);
    blockNotifications = b('blockNotifications', blockNotifications);
    blockTabnabbing = b('blockTabnabbing', blockTabnabbing);
    blockClickjacking = b('blockClickjacking', blockClickjacking);
    blockHistoryHijack = b('blockHistoryHijack', blockHistoryHijack);
    blockStickyVideos = b('blockStickyVideos', blockStickyVideos);
    preventCls = b('preventCls', preventCls);
    protectTyposquatting = b('protectTyposquatting', protectTyposquatting);
  }

  /// Loads persisted blocker flags and per-host exceptions from SharedPreferences.
  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final disabledList = prefs.getStringList(disabledHostsPrefsKey);
      if (disabledList != null) {
        _disabledHosts
          ..clear()
          ..addAll(disabledList.map(normalizeHost).where((h) => h.isNotEmpty));
      }
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        applyMap(decoded);
      }
    } catch (_) {}
  }

  /// Persists current blocker flags and per-host exceptions to SharedPreferences.
  Future<void> saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(toMap()));
      await prefs.setStringList(disabledHostsPrefsKey, _disabledHosts.toList()..sort());
    } catch (_) {}
  }

  /// Persists the per-host Shield exception list cleanly.
  Future<void> saveDisabledHosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(disabledHostsPrefsKey, _disabledHosts.toList()..sort());
    } catch (_) {}
  }

  /// Restores default shield toggles and persists them.
  Future<void> resetDefaults() async {
    enabled = true;
    blockAds = true;
    blockTrackers = true;
    blockAnnoyances = true;
    blockCryptominers = true;
    blockPhishing = true;
    blockDriveByDownloads = true;
    blockMalware = true;
    blockTypoSquatting = true;
    block3rdPartyCookies = false;
    blockWebRTC = false;
    blockPopups = true;
    blockNotifications = true;
    blockTabnabbing = true;
    blockClickjacking = true;
    blockHistoryHijack = true;
    blockStickyVideos = true;
    preventCls = true;
    protectTyposquatting = true;
    await saveSettings();
  }

  // ── Filters (deterministic, first-party) ──────────────────────────────────

  /// Returns JavaScript to inject into a web page for ad blocking.
  String generateBlockerScript(String url, {bool devTools = false}) {
    final buf = StringBuffer();
    if (blockAds) {
      buf.writeln(_adBlockFilters());
    }
    if (blockTrackers) {
      buf.writeln(_trackerBlockFilters());
    }
    if (blockAnnoyances) {
      buf.writeln(_annoyanceFilters());
    }
    if (blockNotifications) {
      buf.writeln(_notificationFilters());
    }
    if (blockStickyVideos) {
      buf.writeln(_stickyVideoFilters());
    }
    buf.writeln(_commonBlockLogic());
    if (devTools) {
      buf.writeln(_devToolsHelpers());
    }
    return buf.toString();
  }

  /// Returns CSS to hide blocked elements.
  String getBlockingCss() {
    final parts = <String>[];
    if (blockAds) {
      parts.add(_adCss());
    }
    if (blockTrackers) {
      parts.add(_trackerCss());
    }
    if (blockAnnoyances) {
      parts.add(_annoyanceCss());
    }
    return parts.join('\n');
  }

  /// Returns a content-blocking rules JSON string (for in-app webview).
  String getContentBlockerRules() {
    final rules = <Map<String, dynamic>>[];
    if (blockAds) {
      rules.addAll(_adBlockRules());
    }
    if (blockTrackers) {
      rules.addAll(_trackerBlockRules());
    }
    if (blockAnnoyances) {
      rules.addAll(_annoyanceRules());
    }
    return jsonEncode(rules);
  }

  // Re-expose for backward compat
  bool get isEnabled => enabled;

  /// Check if a URL should be blocked.
  bool shouldBlock(String url) {
    if (!enabled) return false;
    final lower = url.toLowerCase();
    final uri = Uri.tryParse(lower);
    final host = uri?.host ?? '';
    if (host.isEmpty) return false;
    // Never block loopback fixtures or trusted sites at the page level.
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return false;
    }
    if (_isTrustedHost(url)) return false;
    final hostAndPath = '$host${uri?.path ?? ''}';
    final pathAndQuery = '${uri?.path ?? ''}${uri != null && uri.hasQuery ? '?${uri.query}' : ''}';
    if (blockAds && _isAd(host, hostAndPath)) return true;
    if (blockTrackers && _isTracker(host, hostAndPath)) return true;
    if (blockMalware && _isMalware(host, pathAndQuery)) return true;
    if (blockPhishing && _isPhishing(host)) return true;
    if (protectTyposquatting && _isTypoSquat(host)) return true;
    return false;
  }

  /// Hosts that must never be matched by broad ad/tracker substrings.
  static const _trustedHosts = <String>{
    'google.com', 'gstatic.com', 'googleapis.com', 'googleusercontent.com',
    'googlevideo.com', 'youtube.com', 'youtu.be', 'ytimg.com', 'ggpht.com',
    'bing.com', 'live.com', 'microsoft.com', 'microsoftonline.com',
    'office.com', 'msn.com', 'duckduckgo.com', 'yahoo.com', 'yandex.com',
    'openai.com', 'chatgpt.com', 'anthropic.com', 'claude.ai',
    'perplexity.ai', 'gemini.google.com', 'copilot.microsoft.com',
    'facebook.com', 'fbcdn.net', 'instagram.com', 'cdninstagram.com',
    'twitter.com', 'x.com', 'twimg.com', 'linkedin.com', 'licdn.com',
    'reddit.com', 'redd.it', 'redditstatic.com',
    'amazon.com', 'media-amazon.com', 'apple.com', 'icloud.com',
    'github.com', 'githubusercontent.com', 'github.io',
    'stackoverflow.com', 'cloudflare.com', 'wikipedia.org', 'wikimedia.org',
    'netflix.com', 'spotify.com', 'discord.com', 'telegram.org',
  };

  static bool _isTrustedHost(String url) {
    try {
      final host = Uri.parse(url).host.toLowerCase();
      if (host.isEmpty) return false;
      var h = host;
      while (h.isNotEmpty) {
        if (_trustedHosts.contains(h)) return true;
        final dot = h.indexOf('.');
        if (dot < 0) break;
        h = h.substring(dot + 1);
      }
    } catch (_) {}
    return false;
  }


  static bool _matchesHostPattern(String host, String pattern) {
    if (pattern.startsWith('.') || pattern.endsWith('.')) {
      return host.contains(pattern);
    }
    return host == pattern || host.endsWith('.$pattern');
  }

  bool _isAd(String host, String hostAndPath) => _adPatterns.any(
        (p) => p.contains('/') ? hostAndPath.contains(p) : _matchesHostPattern(host, p),
      );
  bool _isTracker(String host, String hostAndPath) => _trackerPatterns.any(
        (p) => p.contains('/') ? hostAndPath.contains(p) : _matchesHostPattern(host, p),
      );
  bool _isMalware(String host, String pathAndQuery) =>
      _malwareHostPatterns.any((p) => _matchesHostPattern(host, p)) ||
      _malwareExecutablePatterns.any((p) => pathAndQuery.contains(p));
  bool _isPhishing(String host) =>
      _phishingPatterns.any((p) => _matchesHostPattern(host, p));
  bool _isTypoSquat(String host) =>
      _typoSquatPatterns.any((p) => _matchesHostPattern(host, p));

  // ── Embedded filter lists ─────────────────────────────────────────────────

  static const _adPatterns = [
    'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
    'google-analytics.com', 'googletagmanager.com', 'adservice.google.com',
    'pagead2.googlesyndication.com', 'adserver.', 'ad.doubleclick.net',
    'adzerk.net', 'exelator.com', 'scorecardresearch.com', 'adsrvr.org',
    'adsymptotic.com', 'adnxs.com', 'rubiconproject.com', 'criteo.com',
    'criteo.net', 'casalemedia.com', 'openx.net', 'pubmatic.com',
    'contextweb.com', 'bidswitch.net', 'agkn.com', 'media.net',
    'advertising.com', 'atdmt.com', 'bluekai.com', 'demdex.net',
    'adsafeprotected.com', 'moatads.com', 'adroll.com', 'outbrain.com',
    'taboola.com', 'exponential.com', 'tribalfusion.com', 'turn.com',
    'revjet.com', 'adbrn.com', 'adfusion.com', 'adk2.com', 'admonkey.com',
    'adthis.com', 'bravenet.com', 'burstnet.com', 'clicksor.com',
    'fastclick.com', 'popads.net', 'propellerads.com', 'trafficforce.com',
    'adsterra.com', 'adcash.com', 'exoclick.com', 'juicyads.com',
    'ad-maven.com', 'popunder.net', 'plugrush.com', 'revenuehits.com',
    'ero-advertising.com', 'adultadvertising.com', 'adxpansion.com',
    'adbooth.com', 'adbrite.com', 'adbutler.com', 'adultad.net',
    'advertisingbox.com', 'adzones.com', 'affiliate.com', 'bannerconnect.com',
    'bannerspace.com', 'caniamedia.com', 'clickthru.net', 'cyberbounty.com',
    'displayads.com', 'e-advertising.com', 'feedbanner.com',
    'globaladvertising.com', 'gorgeousads.com', 'hotlog.com',
    'infinityads.com', 'intelliads.com', 'leadclick.com', 'madisonavenue.com',
    'mads.com', 'marketadvertising.com', 'mediaon.com', 'nuffnang.com',
    'omgads.com', 'oxado.com', 'partneradvertising.com', 'pheedo.com',
    'pinads.com', 'popupad.net', 'pro-advertising.com', 'pulsead.com',
    'retargetad.com', 'smartadserver.com', 'spacash.com', 'specificmedia.com',
    'sumo.com', 'trafficadbar.com', 'trafficfactory.com', 'tribalad.com',
    'underconstruction.com', 'valuead.com', 'venturead.com', 'vibrantmedia.com',
    'web广告.com', 'xad.com', 'yieldmanager.com', 'zedo.com',
  ];

  static const _trackerPatterns = [
    'facebook.com/tr/', 'facebook.com/plugins/', 'connect.facebook.net',
    'platform.twitter.com', 'pixel.quantserve.com', 'pixel.rubiconproject.com',
    'static.hotjar.com', 'script.hotjar.com', 'vars.hotjar.com',
    'mc.yandex.ru', 'd37gvrvc0wt4s1.cloudfront.net',
    'www.google-analytics.com', 'ssl.google-analytics.com',
    'stats.g.doubleclick.net', 'analytics.twitter.com',
    'bat.bing.com', 'bat.r.msn.com', 'ads.linkedin.com',
    'px.ads.linkedin.com', 'snap.licdn.com', 'www.linkedin.com/px',
    'amazon-adsystem.com', 'pixel.adsafeprotected.com',
    'dpm.demdex.net', 'tags.bluekai.com', 'ib.adnxs.com',
    'secure.adnxs.com', 'sync.1rx.io', 'sync.mathtag.com',
    'pixel.tapad.com', 'idsync.rlcdn.com', 'sync.crwdcntrl.net',
    'd.turn.com', 'sync.adkernel.com', 'tag.yieldoptimizer.com',
    'bounceexchange.com', 'cdn.heapanalytics.com', 'cdn.segment.com',
    'api.segment.io', 'js.hs-scripts.com', 'track.hubspot.com',
    'analytics.pinterest.com', 'ads.pinterest.com', 'ct.pinterest.com',
    'static.ads-twitter.com', 'analytics.snapchat.com', 'tr.snapchat.com',
    's.pinimg.com/ct/', 'sc-static.net/scevent.min.js',
  ];

  static const _malwareExecutablePatterns = [
    '.exe?', '.scr?', '.bat?', '.cmd?', '.ps1?', '.vbs?',
  ];

  // Strictly host-level indicators; never match benign article words in paths.
  static const _malwareHostPatterns = [
    'malware.', 'trojan.', 'ransomware.', 'keylogger.',
  ];

  static const _phishingPatterns = [
    '.secure-login.', 'account-verify.', 'banking-secure.',
    'update-payment.', 'verify-account.', 'secure-signin.',
    'password-reset-confirm.', 'security-check.',
  ];

  static const _typoSquatPatterns = [
    'go0gle.com', 'g00gle.com', 'goog1e.com', 'googie.com', 'googale.com',
    'faceb00k.com', 'facebok.com', 'faceboook.com', 'facebo0k.com',
    'y0utube.com', 'youtuhe.com', 'youtub.com', 'youtube.cm',
    'wikipedia.cm', 'wikipedi.org', 'wikipideia.org',
    'amaz0n.com', 'amzon.com', 'amazn.com', 'amazoon.com',
    'tw1tter.com', 'twiter.com', 'twittr.com', 'twtter.com',
    'instagr4m.com', 'instagrm.com', 'instagrram.com',
    'whatsapp.cm', 'whatsap.com', 'whatssap.com',
  ];

  // ── Script generation helpers ─────────────────────────────────────────────

  String _adBlockFilters() {
    return '''
(function(){
  const ads = [
    'ins.adsbygoogle',
    'iframe[src*="doubleclick"]','iframe[src*="googlead"]','iframe[src*="ads"]',
    'div[class*="ad-container"]','div[class*="ad-wrapper"]','div[class*="ad-slot"]','div[class*="ad-unit"]',
    'div[class*="ad-banner"]','div[class*="ad-box"]','div[class*="ad-section"]',
    'div[id*="ad-container"]','div[id*="ad-wrapper"]','div[id*="ad-slot"]','div[id*="ad-unit"]',
    'aside[class*="ad-"]',
    'div[class*="sponsor"]','div[class*="promo"]','div[id*="sponsor"]','div[id*="promo"]',
    'div[class*="banner-ad"]','div[id*="banner-ad"]','div[class*="commercial"]',
    'amp-ad','amp-embed[type*="ad"]','[data-ad]','[data-ad-slot]','[data-ad-unit]',
    '.ad-container','.ad-wrapper','.adsbygoogle','.ad-slot','.ad-unit',
    '.sponsored-content','.sponsored-post','.promoted-content',
    '.native-ad','.in-feed-ad','.article-ad','.sidebar-ad',
    '#ad-container','#ad-wrapper','#adsbygoogle','#ad-slot','#ad-unit',
    '.post-ad','.content-ad','.header-ad','.footer-ad',
    '.advertisement','.advertisement-box','.advertising',
    '.ad-label','.ad-text','.ad-image','.ad-link',
    'div[class*="advert-"]','div[class*="advert_"]','div[id*="advert-"]','div[id*="advert_"]',
    'div[class*="Ad-container"]','div[class*="Ad-wrapper"]',
    'amp-ad-container',
  ];
  function hide(sel) {
    document.querySelectorAll(sel).forEach(el => { if(el && el.style) el.style.display = 'none'; });
  }
  ads.forEach(hide);
})();
''';
  }

  String _trackerBlockFilters() {
    return '''
(function(){
  const trackers = [
    'script[src*="analytics"]','script[src*="tracking"]','script[src*="pixel"]',
    'img[src*="pixel"]','img[src*="analytics"]','img[src*="tracking"]',
    'script[src*="hotjar"]','script[src*="fullstory"]','script[src*="heap"]',
    'script[src*="segment"]','script[src*="mouseflow"]',
    'script[src*="crazyegg"]','script[src*="optimizely"]','script[src*="vwo"]',
    'noscript[src*="analytics"]','noscript[src*="pixel"]',
  ];
  function kill(sel) {
    document.querySelectorAll(sel).forEach(el => el.remove());
  }
  trackers.forEach(kill);
})();
''';
  }

  // Leave consent UI to the site and user. Hiding a live modal can leave the
  // rest of the document inert, with no visible way to make a choice.
  static const _annoyanceSelectors = [
    '.newsletter-popup',
    '.subscribe-popup',
    '.email-popup',
    '.signup-popup',
    '.app-download-banner',
    '.app-promo',
    '.mobile-app-banner',
  ];

  String _annoyanceFilters() {
    final selectors = jsonEncode([
      ..._annoyanceSelectors,
      '.survey-popup',
      '.feedback-popup',
      '.rating-popup',
      '.review-popup',
    ]);
    return '''
(function(){
  const annoy = $selectors;
  function hide(sel) {
    document.querySelectorAll(sel).forEach(el => { if(el && el.style) el.style.display = 'none'; });
  }
  annoy.forEach(hide);
})();
''';
  }

  String _notificationFilters() {
    return '''
(function(){
  try {
    if (window.Notification && typeof Notification.requestPermission === 'function') {
      Notification.requestPermission = function(cb) {
        try { if (typeof cb === 'function') cb('denied'); } catch(e) {}
        return Promise.resolve('denied');
      };
    }
    if (navigator.permissions && typeof navigator.permissions.query === 'function') {
      var origQuery = navigator.permissions.query.bind(navigator.permissions);
      navigator.permissions.query = function(desc) {
        if (desc && desc.name === 'notifications') {
          return Promise.resolve({ state: 'denied', onchange: null });
        }
        return origQuery(desc);
      };
    }
  } catch(e) {}
})();
''';
  }

  String _stickyVideoFilters() {
    return '''
(function(){
  function unstick() {
    try {
      var vw = window.innerWidth || document.documentElement.clientWidth || 0;
      var vh = window.innerHeight || document.documentElement.clientHeight || 0;
      document.querySelectorAll('video').forEach(function(v) {
        var el = v.parentElement;
        var depth = 0;
        while (el && el !== document.body && depth < 4) {
          var style = window.getComputedStyle(el);
          if (style.position === 'fixed') {
            var rect = el.getBoundingClientRect();
            var covers = (vw > 0 && rect.width >= vw * 0.3) || (vh > 0 && rect.height >= vh * 0.3);
            if (covers) {
              el.style.setProperty('position', 'static', 'important');
              el.style.setProperty('inset', 'auto', 'important');
              el.style.setProperty('z-index', 'auto', 'important');
            }
          }
          el = el.parentElement;
          depth++;
        }
      });
    } catch(e) {}
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', unstick);
  } else {
    unstick();
  }
  if (window._makawStickyTimer) clearInterval(window._makawStickyTimer);
  window._makawStickyTimer = setInterval(unstick, 3000);
})();
''';
  }

  String _commonBlockLogic() {
    return '''
(function(){
  // NOTE: Do NOT tamper with navigator.plugins/languages/permissions/webdriver here.
  // Stealth overrides make Google and other bot-detection engines serve a blank page.
  // NOTE: Do NOT kill cookies, service workers, or sendBeacon — they break logins, PWAs, and normal page behavior
})();
''';
  }

  String _devToolsHelpers() {
    return '''
window.__blockerInfo = {
  version: "1.0",
  adsBlocked: 0,
  trackersBlocked: 0,
  annoyancesBlocked: 0,
};
// Override MutationObserver to count blocks
const origObs = MutationObserver;
window.MutationObserver = function(cb) {
  return new origObs(function(mutations) {
    mutations.forEach(function(m) {
      m.addedNodes.forEach(function(n) {
        if(n.nodeType === 1) {
          const tag = n.tagName || '';
          const cls = n.className || '';
          const id = n.id || '';
          if(tag.match(/^IFRAME|^SCRIPT|^IMG|^DIV/) &&
             (cls.match(/ad|tracker|cookie|popup/i) || id.match(/ad|tracker|cookie|popup/i))) {
            window.__blockerInfo.adsBlocked++;
          }
        }
      });
    });
    cb(mutations);
  });
};
''';
  }

  // ── CSS helpers ───────────────────────────────────────────────────────────

  String _adCss() {
    return '''
ins.adsbygoogle,
iframe[src*="doubleclick"], iframe[src*="googlead"], iframe[src*="ads"],
div[class*="ad-container"], div[class*="ad-wrapper"], div[class*="ad-slot"], div[class*="ad-unit"],
div[class*="ad-banner"], div[class*="ad-box"], div[class*="ad-section"],
div[id*="ad-container"], div[id*="ad-wrapper"], div[id*="ad-slot"], div[id*="ad-unit"],
div[class*="sponsor"], div[class*="promo"], div[class*="banner-ad"],
amp-ad, amp-embed[type*="ad"], [data-ad], [data-ad-slot], [data-ad-unit],
.ad-container, .ad-wrapper, .adsbygoogle, .ad-slot, .ad-unit,
.sponsored-content, .sponsored-post, .promoted-content,
.advertisement, .advertisement-box, .advertising,
div[class*="advert-"], div[class*="advert_"], div[id*="advert-"], div[id*="advert_"] { display: none !important; }
''';
  }

  String _trackerCss() {
    return '''
iframe[src*="analytics"],
#facebook, #twitter-widget, #twitter-follow { display: none !important; }
''';
  }

  String _annoyanceCss() =>
      '${_annoyanceSelectors.join(', ')} { display: none !important; }';

  // ── Content blocker rules (JSON) ──────────────────────────────────────────

  List<Map<String, dynamic>> _adBlockRules() {
    return _adPatterns.map((p) => {
      'trigger': {'url-filter': '.*$p.*'},
      'action': {'type': 'block'}
    }).toList();
  }

  List<Map<String, dynamic>> _trackerBlockRules() {
    return _trackerPatterns.map((p) => {
      'trigger': {'url-filter': '.*$p.*'},
      'action': {'type': 'block'}
    }).toList();
  }

  List<Map<String, dynamic>> _annoyanceRules() {
    return [];
  }

  bool shouldBlockUrl(String url) {
    return shouldBlock(url);
  }

  static const _dangerousDownloadExtensions = <String>{
    '.apk', '.apks', '.xapk', '.exe', '.msi', '.bat', '.cmd', '.ps1',
    '.vbs', '.scr', '.jar', '.dmg', '.pkg', '.deb', '.rpm', '.iso',
  };

  bool isDangerousDownload(String urlOrFilename) {
    final lower = urlOrFilename.toLowerCase().split('?').first;
    for (final ext in _dangerousDownloadExtensions) {
      if (lower.endsWith(ext)) return true;
    }
    return false;
  }

  String get fullUserScript {
    if (!enabled) return '';
    return generateBlockerScript('', devTools: false);
  }
}
