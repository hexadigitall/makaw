using Makaw.Desktop.Domain;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

internal enum PopupDecision
{
    AllowInNewTab,
    AllowAsPopup,
    BlockHarmful,
    BlockWithPrompt,
}

internal static class BrowserContentShield
{
    private static readonly object PauseGate = new();
    private static readonly HashSet<string> PausedHosts = new(StringComparer.OrdinalIgnoreCase);

    internal static bool Enabled { get; set; } = true;
    internal static bool BlockAds { get; set; } = true;
    internal static bool BlockTrackers { get; set; } = true;
    internal static bool BlockPopups { get; set; } = true;
    internal static bool BlockAnnoyances { get; set; } = true;
    internal static bool BlockMalware { get; set; } = true;
    internal static bool BlockClickjacking { get; set; } = true;
    internal static bool BlockTabnabbing { get; set; } = true;
    internal static bool BlockNotifications { get; set; } = true;
    internal static bool BlockDriveByDownloads { get; set; } = true;
    internal static bool HttpsOnlyMode { get; set; } = false;

    internal static void ApplySettings(MakawAppSettings settings)
    {
        Enabled = settings.ContentShieldEnabled;
        BlockAds = settings.BlockAds;
        BlockTrackers = settings.BlockTrackers;
        BlockPopups = settings.BlockPopups;
        BlockAnnoyances = settings.BlockAnnoyances;
        BlockMalware = settings.BlockMalware;
        BlockClickjacking = settings.BlockClickjacking;
        BlockTabnabbing = settings.BlockTabnabbing;
        BlockNotifications = settings.BlockNotifications;
        BlockDriveByDownloads = settings.BlockDriveByDownloads;
        HttpsOnlyMode = settings.HttpsOnlyMode;
        lock (PauseGate)
        {
            PausedHosts.Clear();
            if (settings.ShieldPausedHosts is { } list)
            {
                foreach (var h in list)
                {
                    if (!string.IsNullOrWhiteSpace(h)) PausedHosts.Add(h.Trim());
                }
            }
        }
    }

    internal static IReadOnlyList<string> GetPausedHosts()
    {
        lock (PauseGate) return PausedHosts.OrderBy(h => h, StringComparer.OrdinalIgnoreCase).ToArray();
    }

    internal static bool RemovePausedHost(string host)
    {
        if (string.IsNullOrWhiteSpace(host)) return false;
        lock (PauseGate) return PausedHosts.Remove(host.Trim());
    }

    internal static bool IsSitePaused(string? host)
    {
        if (string.IsNullOrWhiteSpace(host)) return false;
        lock (PauseGate) return PausedHosts.Contains(host);
    }

    internal static bool ToggleSitePause(string? host)
    {
        if (string.IsNullOrWhiteSpace(host)) return false;
        lock (PauseGate)
        {
            if (PausedHosts.Remove(host)) return false;
            PausedHosts.Add(host);
            return true;
        }
    }

    private static readonly string[] BlockedDomainSuffixes =
    [
        // Major ad & tracking networks
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com",
        "googletagmanager.com", "adservice.google.com", "pagead2.googlesyndication.com", "adnxs.com",
        "taboola.com", "outbrain.com", "criteo.com", "criteo.net", "scorecardresearch.com",
        "amazon-adsystem.com", "adsrvr.org", "pubmatic.com", "rubiconproject.com", "moatads.com",
        "hotjar.com", "quantserve.com", "connect.facebook.net", "analytics.tiktok.com",
        "openx.net", "casalemedia.com", "indexexchange.com", "bidswitch.net", "sharethrough.com",
        "triplelift.com", "smartadserver.com", "appnexus.com", "media.net", "adform.net",
        "zemanta.com", "teads.tv", "undertone.com", "advertising.com", "yieldmo.com",
        "buysellads.com", "carbonads.net", "clarity.ms", "mixpanel.com", "segment.io",
        "amplitude.com", "fullstory.com", "mouseflow.com", "luckyorange.com", "crazyegg.com",
        "chartbeat.com", "omtrdc.net", "2o7.net", "demdex.net", "krxd.net", "bluekai.com",
        "exelator.com", "rlcdn.com", "tapad.com", "liadm.com", "crwdcntrl.net", "agkn.com",

        // Popunder, push-notification & streaming-hijack ad networks
        "propellerads.com", "propellerclick.com", "monetag.com", "onclkds.com", "onclickalgo.com",
        "onclickmax.com", "popads.net", "popcash.net", "popmyads.com", "exoclick.com",
        "exosrv.com", "realsrv.com", "juicyads.com", "trafficjunky.net", "trafficstars.com",
        "adsterra.com", "adsterratools.com", "highperformanceformat.com", "topcreativeformat.com",
        "profitablegate.com", "effectivegatecpm.com", "effectivedisplaycontent.com", "hilltopads.net",
        "clickadu.com", "clickaine.com", "admaven.com", "ad-maven.com", "adcash.com",
        "acscdn.com", "galaksion.com", "bidvertiser.com", "mgid.com", "revcontent.com",
        "adskeeper.com", "adskeeper.co.uk", "pushame.com", "richpush.co", "rollerads.com",
        "evadav.com", "pushhouse.net", "kadam.net", "daopush.com", "shortz.io",
        "alwingulla.com", "glimtors.net", "thaudray.com", "waisheph.com", "betterybann.com",
        "betterbanners.net", "pemsrv.com", "syndication.realsrv.com", "s3xified.com",
        "bongacams.com", "chaturbate.com", "livejasmin.com", "1xbet.com", "melbet.com",
        "betway.com", "parimatch.com", "shrtfly.com", "linkvertise.com", "ouo.io",
        "shrinkme.io", "bc.vc", "adf.ly", "adfly.com", "zippyshare.bid", "fastclick.net",
        "serving-sys.com", "flashtalking.com", "adcolony.com", "applovin.com", "unityads.unity3d.com",
        "inmobi.com", "vungle.com", "ironsrc.com", "chartboost.com",
    ];

    private static readonly string[] SuspiciousSubresourceTokens =
    [
        "/makaw-blocked-ad/",
        "/popunder",
        "/clickunder",
        "/pagead/",
        "/adserver",
        "/vast.xml",
        "/vpaid",
        "popunder.js",
        "pop.min.js",
        "adblock-detect",
    ];

    private static readonly string[] TrustedPopupHosts =
    [
        "accounts.google.com",
        "login.microsoftonline.com",
        "login.live.com",
        "github.com",
        "appleid.apple.com",
        "auth0.com",
        "okta.com",
        "uopeople.edu",
        "learn.uopeople.edu",
        "paystack.com",
        "checkout.stripe.com",
        "stripe.com",
        "paypal.com",
        "flutterwave.com",
        "wa.me",
        "api.whatsapp.com",
    ];

    /// <summary>
    /// Non-destructive CSS + clickjack-overlay shield injected into web documents.
    /// Explicitly spares headers, navs, footers, forms, real dialogs, and CAPTCHA/Turnstile elements.
    /// </summary>
    internal const string CosmeticShieldScript = @"
(function(){
  if (window.__makawCosmeticShieldInstalled) return;
  window.__makawCosmeticShieldInstalled = true;
  if (window.__makawCosmeticShieldEnabled === undefined) window.__makawCosmeticShieldEnabled = true;

  function applyCosmeticCss(){
    if (!window.__makawCosmeticShieldEnabled) {
      var old = document.getElementById('makaw-shield-css');
      if (old) old.remove();
      return;
    }
    if (document.getElementById('makaw-shield-css')) return;
    var style = document.createElement('style');
    style.id = 'makaw-shield-css';
    style.textContent = [
      'ins.adsbygoogle',
      '.adsbygoogle',
      '[id^=""div-gpt-ad""]',
      'iframe[src*=""doubleclick.net""]',
      'iframe[src*=""googlesyndication.com""]',
      'iframe[src*=""adsterra""]',
      'iframe[src*=""exoclick""]',
      'iframe[src*=""propellerads""]',
      'iframe[src*=""highperformanceformat""]',
      '[class*=""popunder""]',
      '[id*=""popunder""]'
    ].join(',') + '{ display: none !important; pointer-events: none !important; }';
    (document.head || document.documentElement).appendChild(style);
  }

  function isProtectedElement(el){
    if (!el || el.nodeType !== 1) return true;
    var tag = (el.tagName || '').toLowerCase();
    if (tag === 'html' || tag === 'body' || tag === 'header' || tag === 'nav' || tag === 'footer' || tag === 'main' || tag === 'form') return true;
    if (el.getAttribute && (el.getAttribute('role') === 'dialog' || el.getAttribute('role') === 'banner' || el.getAttribute('role') === 'navigation')) return true;
    var idCls = ((el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '')).toLowerCase();
    if (idCls.indexOf('captcha') >= 0 || idCls.indexOf('turnstile') >= 0 || idCls.indexOf('cf-') >= 0) return true;
    if (el.querySelector && el.querySelector('input,textarea,select,video,canvas,iframe[src*=""turnstile""],iframe[src*=""recaptcha""],iframe[src*=""hcaptcha""]')) return true;
    return false;
  }

  function sweepClickjackOverlays(){
    if (!window.__makawCosmeticShieldEnabled || !document.body) return;
    try {
      var vw = window.innerWidth || document.documentElement.clientWidth;
      var vh = window.innerHeight || document.documentElement.clientHeight;
      if (vw < 200 || vh < 200) return;
      var nodes = document.body.children;
      for (var i = 0; i < nodes.length && i < 60; i++) {
        var el = nodes[i];
        if (isProtectedElement(el)) continue;
        var st = window.getComputedStyle(el);
        if (st.position !== 'fixed' && st.position !== 'absolute') continue;
        var z = parseInt(st.zIndex, 10);
        if (isNaN(z) || z < 999) continue;
        var rect = el.getBoundingClientRect();
        if (rect.width < vw * 0.75 || rect.height < vh * 0.75) continue;
        var op = parseFloat(st.opacity || '1');
        var bg = st.backgroundColor || '';
        var isTransparentBg = bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)';
        var txt = (el.innerText || '').trim();
        if (op < 0.08 || (isTransparentBg && txt.length === 0)) {
          el.style.setProperty('display', 'none', 'important');
          el.style.setProperty('pointer-events', 'none', 'important');
        }
      }
    } catch (_) {}
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function(){ applyCosmeticCss(); sweepClickjackOverlays(); });
  } else {
    applyCosmeticCss();
    sweepClickjackOverlays();
  }
  setTimeout(sweepClickjackOverlays, 1200);
})();
";

    internal static bool IsBlockedAdHost(Uri uri)
    {
        var host = uri.Host;
        if (string.IsNullOrEmpty(host)) return false;
        foreach (var suffix in BlockedDomainSuffixes)
        {
            if (host.Equals(suffix, StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith("." + suffix, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }
        return false;
    }

    internal static bool ShouldBlock(Uri uri, CoreWebView2WebResourceContext context, string? pageHost = null)
    {
        if (!Enabled || IsSitePaused(pageHost)) return false;
        if (context == CoreWebView2WebResourceContext.Document) return false;

        if ((BlockAds || BlockTrackers || BlockMalware) && IsBlockedAdHost(uri)) return true;

        var abs = uri.AbsoluteUri;
        if (BlockAds || BlockPopups || BlockAnnoyances)
        {
            foreach (var token in SuspiciousSubresourceTokens)
            {
                if (abs.Contains(token, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
        }
        return false;
    }

    internal static bool ShouldBlockTopLevelNavigation(Uri target, Uri? currentPage)
    {
        if (!Enabled || IsSitePaused(currentPage?.IdnHost)) return false;
        if ((BlockAds || BlockMalware) && IsBlockedAdHost(target)) return true;
        var pathAndQuery = target.PathAndQuery;
        return BlockPopups && currentPage is not null &&
               !SameRegistrableDomain(currentPage, target) &&
               (pathAndQuery.Contains("popunder", StringComparison.OrdinalIgnoreCase) ||
                pathAndQuery.Contains("clickunder", StringComparison.OrdinalIgnoreCase) ||
                pathAndQuery.Contains("/afu.php", StringComparison.OrdinalIgnoreCase));
    }

    internal static PopupDecision ClassifyPopup(Uri target, Uri? openerPage, bool isUserInitiated, bool hasWindowSizeFeatures)
    {
        if (!BrowserAddress.Allows(target)) return PopupDecision.BlockHarmful;
        if (!Enabled || !BlockPopups || IsSitePaused(openerPage?.IdnHost))
            return hasWindowSizeFeatures ? PopupDecision.AllowAsPopup : PopupDecision.AllowInNewTab;

        if ((BlockAds || BlockMalware) && IsBlockedAdHost(target)) return PopupDecision.BlockHarmful;

        var pq = target.PathAndQuery;
        if (pq.Contains("popunder", StringComparison.OrdinalIgnoreCase) ||
            pq.Contains("clickunder", StringComparison.OrdinalIgnoreCase) ||
            pq.Contains("/afu.php", StringComparison.OrdinalIgnoreCase))
        {
            return PopupDecision.BlockHarmful;
        }

        if (!isUserInitiated)
        {
            return PopupDecision.BlockWithPrompt;
        }

        if (IsTrustedPopupHost(target))
        {
            return hasWindowSizeFeatures ? PopupDecision.AllowAsPopup : PopupDecision.AllowInNewTab;
        }

        if (openerPage is not null && SameRegistrableDomain(openerPage, target))
        {
            return hasWindowSizeFeatures ? PopupDecision.AllowAsPopup : PopupDecision.AllowInNewTab;
        }

        // Cross-origin popup with forced popup dimensions or suspicious query tracking is treated as popunder hijack unless user clicks Allow once.
        if (Enabled && hasWindowSizeFeatures)
        {
            return PopupDecision.BlockWithPrompt;
        }

        return PopupDecision.AllowInNewTab;
    }

    internal static bool SameRegistrableDomain(Uri? a, Uri? b)
    {
        if (a is null || b is null) return false;
        var ha = RegistrableDomain(a.Host);
        var hb = RegistrableDomain(b.Host);
        return ha.Length > 0 && string.Equals(ha, hb, StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsTrustedPopupHost(Uri target)
    {
        var host = target.Host;
        foreach (var trusted in TrustedPopupHosts)
        {
            if (host.Equals(trusted, StringComparison.OrdinalIgnoreCase) ||
                host.EndsWith("." + trusted, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }
        return false;
    }

    private static string RegistrableDomain(string host)
    {
        if (string.IsNullOrEmpty(host)) return "";
        if (host.Equals("localhost", StringComparison.OrdinalIgnoreCase) || Uri.CheckHostName(host) != UriHostNameType.Dns)
            return host;
        var parts = host.Split('.', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length >= 2 ? $"{parts[^2]}.{parts[^1]}" : host;
    }
}
