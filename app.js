(function () {
  'use strict';

  var OWNER = 'hexadigitall';
  var REPO = 'makaw';
  var RELEASES_PAGE = 'https://github.com/' + OWNER + '/' + REPO + '/releases';
  var RELEASES_API = 'https://api.github.com/repos/' + OWNER + '/' + REPO + '/releases?per_page=15';

  var ASSET_NAMES = {
    apk: 'app-arm64-v8a-release.apk',
    apk32: 'app-armeabi-v7a-release.apk',
    apk64x: 'app-x86_64-release.apk',
    sha256: 'SHA256.txt',
    win: 'makaw-windows-x64.zip',
    mac: 'makaw-macos.zip',
    linux: 'makaw-linux-x64.tar.gz'
  };

  var LABELS = {
    apk: 'Android APK (ARM64)',
    win: 'Windows ZIP',
    mac: 'macOS ZIP',
    linux: 'Linux tarball'
  };

  var EXTS = {
    apk: 'APK',
    win: 'ZIP',
    mac: 'ZIP',
    linux: 'tar.gz'
  };

  // Safe static defaults (never depend solely on API quota; zero 404 links).
  var resolved = {
    apk: {
      url: RELEASES_PAGE + '/latest/download/' + ASSET_NAMES.apk,
      tag: 'v1.0.15',
      size: 0
    },
    apk32: {
      url: RELEASES_PAGE + '/latest/download/' + ASSET_NAMES.apk32,
      tag: 'v1.0.15',
      size: 0
    },
    apk64x: {
      url: RELEASES_PAGE + '/latest/download/' + ASSET_NAMES.apk64x,
      tag: 'v1.0.15',
      size: 0
    },
    sha256: {
      url: RELEASES_PAGE + '/latest/download/' + ASSET_NAMES.sha256,
      tag: 'v1.0.15',
      size: 0
    },
    win: {
      url: RELEASES_PAGE + '/download/v1.0.2.0/' + ASSET_NAMES.win,
      tag: 'v1.0.2.0',
      size: 0
    },
    mac: {
      url: RELEASES_PAGE + '/download/v1.0.2.0/' + ASSET_NAMES.mac,
      tag: 'v1.0.2.0',
      size: 0
    },
    linux: null
  };

  function cleanTag(tag) {
    if (!tag) return '';
    return String(tag).replace(/^android-/i, '');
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
        var label = '\u2b07 Download for ' + (LABELS[detected] || 'your device');
        if (target.tag) label += ' (' + target.tag + ')';
        btn.textContent = label;
        if (sub) {
          var sizeStr = formatMb(target.size);
          sub.textContent = sizeStr
            ? 'Detected: ' + LABELS[detected] + ' \u00b7 ' + sizeStr
            : 'Detected: ' + LABELS[detected];
        }
      } else if (detected === 'linux') {
        btn.setAttribute('href', RELEASES_PAGE);
        btn.setAttribute('target', '_blank');
        btn.textContent = '\u2b07 Browse Makaw Releases';
        if (sub) sub.textContent = 'Linux binaries are not published yet \u2014 view GitHub Releases.';
      } else {
        btn.setAttribute('href', RELEASES_PAGE + '/latest');
        btn.setAttribute('target', '_blank');
        btn.textContent = '\u2b07 Choose Your Platform Below';
        if (sub) sub.textContent = 'Pick Android, Windows, or macOS below.';
      }
    }

    if (meta && resolved.apk) {
      var androidMb = formatMb(resolved.apk.size);
      meta.textContent =
        'Latest Android: ' + resolved.apk.tag +
        (androidMb ? ' (' + androidMb + ')' : '') +
        ' \u00b7 Signed GitHub Release';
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

  function refreshFromGitHub() {
    fetch(RELEASES_API, { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (r) { return r.ok ? r.json() : Promise.reject(); })
      .then(function (releases) {
        if (!Array.isArray(releases)) return;
        var found = {};
        for (var i = 0; i < releases.length; i++) {
          var rel = releases[i];
          if (!rel || rel.draft || !Array.isArray(rel.assets)) continue;
          var tag = cleanTag(rel.tag_name);
          for (var j = 0; j < rel.assets.length; j++) {
            var asset = rel.assets[j];
            if (!asset || !asset.name || !asset.browser_download_url) continue;
            Object.keys(ASSET_NAMES).forEach(function (key) {
              if (!found[key] && asset.name === ASSET_NAMES[key]) {
                found[key] = {
                  url: asset.browser_download_url,
                  tag: tag,
                  size: asset.size || 0
                };
              }
            });
          }
        }
        Object.keys(found).forEach(function (key) {
          resolved[key] = found[key];
        });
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
