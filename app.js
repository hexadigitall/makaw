(function () {
  'use strict';

  var OWNER = 'hexadigitall';
  var REPO = 'makaw';
  var SITE_URL = 'https://makaw.hexadigitall.com/';
  var RELEASES_PAGE = 'https://github.com/' + OWNER + '/' + REPO + '/releases';
  var RELEASES_API = 'https://api.github.com/repos/' + OWNER + '/' + REPO + '/releases?per_page=15';
  var CACHE_KEY = 'makaw_releases_v6';
  var CACHE_TTL_MS = 5 * 60 * 1000;

  var ASSET_MATCHERS = {
    apk:     [/^makaw-.*arm64.*\.apk$/i, /arm64.*\.apk$/i],
    apk32:   [/^makaw-.*armeabi-v7a.*\.apk$/i, /armeabi-v7a.*\.apk$/i],
    apk64x:  [/^makaw-.*x86_64.*\.apk$/i, /x86_64.*\.apk$/i],
    sha256:  [/^sha256.*\.txt$/i],
    win:     [/^Makaw-.*-win-x64-portable\.zip$/i, /^Makaw-.*-x64\.msix$/i, /windows.*\.zip$/i],
    winMsix: [/^Makaw-.*-x64\.msix$/i],
    mac:     [/macos.*\.zip$/i],
    linux:   [/linux.*\.tar\.gz$/i]
  };

  var LABELS = {
    apk:   'Android (64-bit)',
    win:   'Windows (64-bit)',
    mac:   'macOS',
    linux: 'Linux (x64)'
  };

  var EXTS = {
    apk:   'APK',
    win:   'ZIP',
    mac:   'ZIP',
    linux: 'tar.gz'
  };

  // Safe static defaults backed by verified live release URLs.
  var resolved = {
    apk: {
      url: RELEASES_PAGE + '/download/android-v1.0.32/makaw-v1.0.32-arm64-v8a.apk',
      name: 'makaw-v1.0.32-arm64-v8a.apk',
      tag: 'v1.0.32',
      size: 112031667,
      body: ''
    },
    apk32: {
      url: RELEASES_PAGE + '/download/android-v1.0.32/makaw-v1.0.32-armeabi-v7a.apk',
      name: 'makaw-v1.0.32-armeabi-v7a.apk',
      tag: 'v1.0.32',
      size: 141892254,
      body: ''
    },
    apk64x: {
      url: RELEASES_PAGE + '/download/android-v1.0.32/makaw-v1.0.32-x86_64.apk',
      name: 'makaw-v1.0.32-x86_64.apk',
      tag: 'v1.0.32',
      size: 122140349,
      body: ''
    },
    sha256: {
      url: RELEASES_PAGE + '/latest/download/SHA256.txt',
      name: 'SHA256.txt',
      tag: 'v1.0.32',
      size: 365,
      body: ''
    },
    win: {
      url: RELEASES_PAGE + '/download/windows-v3.15.0/Makaw-3.15.0-win-x64-portable.zip',
      name: 'Makaw-3.15.0-win-x64-portable.zip',
      tag: 'v3.15.0',
      size: 125276897,
      body: ''
    },
    winMsix: {
      url: RELEASES_PAGE + '/download/windows-v3.15.0/Makaw-3.15.0-x64.msix',
      name: 'Makaw-3.15.0-x64.msix',
      tag: 'v3.15.0',
      size: 123681218,
      body: ''
    },
    mac: {
      url: RELEASES_PAGE + '/download/v1.0.2.0/makaw-macos.zip',
      name: 'makaw-macos.zip',
      tag: 'v1.0.2.0',
      size: 259770475,
      body: ''
    },
    linux: {
      url: RELEASES_PAGE + '/download/v1.0.1.0/makaw-linux-x64.tar.gz',
      name: 'makaw-linux-x64.tar.gz',
      tag: 'v1.0.1.0',
      size: 18245222,
      body: ''
    }
  };

  function cleanTag(tag) {
    if (!tag) return '';
    return String(tag).replace(/^(android|windows)-/i, '');
  }

  function formatMb(bytes) {
    if (!bytes || bytes <= 0) return '';
    return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
  }

  function osKey() {
    var ua = (navigator.userAgent || '').toLowerCase();
    var platform = (
      navigator.platform ||
      (navigator.userAgentData && navigator.userAgentData.platform) ||
      ''
    ).toLowerCase();
    if (/android/.test(ua)) return 'apk';
    if (/iphone|ipad|ipod/.test(ua)) return null;
    if (/mac|os x/.test(platform) || /macintosh/.test(ua)) return 'mac';
    if (/linux/.test(platform) || /x11/.test(ua)) return 'linux';
    if (/win/.test(platform) || /windows/.test(ua)) return 'win';
    return null;
  }

  function matchAsset(name, patterns) {
    for (var i = 0; i < patterns.length; i++) {
      if (patterns[i].test(name)) return i;
    }
    return -1;
  }

  function resolveReleases(releases) {
    if (!Array.isArray(releases)) return;
    var best = {};

    Object.keys(ASSET_MATCHERS).forEach(function (key) {
      var patterns = ASSET_MATCHERS[key];
      for (var p = 0; p < patterns.length && !best[key]; p++) {
        var rx = patterns[p];
        for (var i = 0; i < releases.length && !best[key]; i++) {
          var rel = releases[i];
          if (!rel || rel.draft || !Array.isArray(rel.assets)) continue;
          for (var j = 0; j < rel.assets.length; j++) {
            var asset = rel.assets[j];
            if (!asset || !asset.name || !asset.browser_download_url) continue;
            if (rx.test(asset.name)) {
              best[key] = {
                url: asset.browser_download_url,
                name: asset.name,
                tag: cleanTag(rel.tag_name),
                size: asset.size || 0,
                body: rel.body || ''
              };
              break;
            }
          }
        }
      }
    });

    Object.keys(best).forEach(function (key) {
      resolved[key] = best[key];
    });
  }

  function applyResolvedLinks() {
    var cards = document.querySelectorAll('.dl-card');
    var detected = osKey();

    Array.prototype.forEach.call(cards, function (card) {
      var key = card.getAttribute('data-asset');
      var info = resolved[key];
      var em = card.querySelector('em');

      card.classList.toggle('recommended', Boolean(detected && detected === key));

      if (info && info.url) {
        card.setAttribute('href', info.url);
        card.removeAttribute('target');
        if (em) {
          var mb = formatMb(info.size);
          var parts = [];
          if (info.tag) parts.push(info.tag);
          parts.push(EXTS[key] || 'Download');
          if (mb) parts.push(mb);
          em.textContent = parts.join(' \u00b7 ');
        }
      } else {
        card.setAttribute('href', RELEASES_PAGE);
        card.setAttribute('target', '_blank');
        if (em) em.textContent = 'View Releases';
      }
    });

    var altMap = {
      'dl-apk-v7a': resolved.apk32,
      'dl-apk-x86': resolved.apk64x,
      'dl-win-msix': resolved.winMsix,
      'dl-sha256': resolved.sha256
    };
    Object.keys(altMap).forEach(function (id) {
      var el = document.getElementById(id);
      if (el && altMap[id] && altMap[id].url) {
        el.setAttribute('href', altMap[id].url);
      }
    });

    var btn = document.getElementById('smart-dl');
    var sub = document.getElementById('plat-sub');
    var meta = document.getElementById('release-meta');

    if (btn) {
      if (detected && resolved[detected] && resolved[detected].url) {
        var target = resolved[detected];
        btn.setAttribute('href', target.url);
        btn.removeAttribute('target');
        btn.textContent = '\u2b07 Download Makaw ' + (target.tag || '');
        if (sub) {
          var subParts = [LABELS[detected] || 'Detected'];
          var sizeStr = formatMb(target.size);
          if (sizeStr) subParts.push(sizeStr);
          if (target.name) subParts.push(target.name);
          sub.textContent = subParts.join(' \u00b7 ');
        }
      } else {
        btn.setAttribute('href', RELEASES_PAGE + '/latest');
        btn.setAttribute('target', '_blank');
        btn.textContent = '\u2b07 Download Makaw';
        if (sub) sub.textContent = 'Choose Android, Windows, macOS, or Linux below.';
      }
    }

    if (meta && resolved.apk) {
      var androidMb = formatMb(resolved.apk.size);
      meta.textContent =
        'Latest Android: ' + resolved.apk.tag +
        (androidMb ? ' (' + androidMb + ')' : '') +
        ' \u00b7 Signed GitHub Release';
    }

    var notesSummary = document.getElementById('release-notes-summary');
    var notesBody = document.getElementById('release-notes-body');
    if (resolved.apk && notesSummary && resolved.apk.tag) {
      notesSummary.textContent = "What's new in " + resolved.apk.tag;
    }
    if (resolved.apk && notesBody && resolved.apk.body) {
      var cleaned = String(resolved.apk.body)
        .replace(/[#*`]/g, '')
        .replace(/\s+/g, ' ')
        .trim();
      if (cleaned) {
        notesBody.textContent = cleaned.length > 320 ? cleaned.slice(0, 317) + '\u2026' : cleaned;
      }
    }
  }

  function wireInteractionsOnce() {
    var sub = document.getElementById('plat-sub');
    var btn = document.getElementById('smart-dl');
    if (btn && !btn.dataset.wired) {
      btn.dataset.wired = '1';
      btn.addEventListener('click', function () {
        if (sub && btn.getAttribute('target') !== '_blank') {
          sub.textContent = 'Starting download from GitHub Releases\u2026';
        }
      });
    }

    var shareBtn = document.getElementById('share-btn');
    if (shareBtn && !shareBtn.dataset.wired) {
      shareBtn.dataset.wired = '1';
      shareBtn.addEventListener('click', function () {
        var ver = resolved.apk && resolved.apk.tag ? ' (' + resolved.apk.tag + ')' : '';
        if (navigator.share) {
          navigator.share({
            title: 'Makaw Download' + ver,
            text: 'Download the latest signed Makaw build' + ver + ':',
            url: SITE_URL
          }).catch(function () {});
          return;
        }
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(SITE_URL).then(function () {
            shareBtn.textContent = 'Link copied!';
            setTimeout(function () { shareBtn.textContent = 'Share link'; }, 2200);
          }).catch(function () {});
        }
      });
    }

    var cards = document.querySelectorAll('.dl-card');
    Array.prototype.forEach.call(cards, function (card) {
      if (card.dataset.wired) return;
      card.dataset.wired = '1';
      card.addEventListener('click', function () {
        if (card.getAttribute('target') === '_blank') return;
        card.classList.add('downloading');
        var em = card.querySelector('em');
        if (em) em.textContent = 'Downloading\u2026';
      });
    });
  }

  function loadCachedReleases() {
    try {
      var raw = sessionStorage.getItem(CACHE_KEY);
      if (!raw) return null;
      var parsed = JSON.parse(raw);
      if (!parsed || !Array.isArray(parsed.data)) return null;
      if (Date.now() - (parsed.ts || 0) > CACHE_TTL_MS) return null;
      return parsed.data;
    } catch (_) {
      return null;
    }
  }

  function saveCachedReleases(data) {
    try {
      sessionStorage.setItem(CACHE_KEY, JSON.stringify({ ts: Date.now(), data: data }));
    } catch (_) {}
  }

  function refreshFromGitHub() {
    var cached = loadCachedReleases();
    if (cached) {
      resolveReleases(cached);
      applyResolvedLinks();
      return;
    }

    fetch(RELEASES_API, { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (r) { return r.ok ? r.json() : Promise.reject(); })
      .then(function (releases) {
        if (Array.isArray(releases)) {
          saveCachedReleases(releases);
          resolveReleases(releases);
        }
      })
      .catch(function () { /* keep static direct defaults */ })
      .then(applyResolvedLinks);
  }

  function init() {
    applyResolvedLinks();
    wireInteractionsOnce();
    refreshFromGitHub();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
