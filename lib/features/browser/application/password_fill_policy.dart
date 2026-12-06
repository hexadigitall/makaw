import 'dart:convert';

/// Pure-Dart security policy for user-initiated, origin-bound credential fill
/// and saving (`PV1`). Zero Flutter UI dependencies.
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
    final host = Uri.parse(url.trim()).host.trim().toLowerCase();
    return _stripWww(host);
  }

  /// Extracts a comparable host from a stored password `url` or `domain`.
  static String? normalizeStoredHost(String domainOrUrl) {
    final raw = domainOrUrl.trim();
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.scheme.isNotEmpty) {
      if (uri.scheme.toLowerCase() == 'https' && uri.host.trim().isNotEmpty) {
        return _stripWww(uri.host.trim().toLowerCase());
      }
      // Stored HTTP/other scheme entries are not matched to HTTPS logins unless explicit host.
      return null;
    }
    // Domain-only string (e.g. "github.com"): must not contain slashes or whitespace.
    if (raw.contains('/') || raw.contains(' ')) return null;
    return _stripWww(raw.toLowerCase());
  }

  /// Exact host match required (rejects `http://`, suffix spoofs like
  /// `github.com.evil.com` or `evil-github.com`, and unrelated subdomains).
  static bool matchesVerifiedOrigin({
    required String entryUrl,
    required String entryDomain,
    required String pageUrl,
  }) {
    final pageHost = canonicalOriginHost(pageUrl);
    if (pageHost == null) return false;
    final storedHost = entryUrl.trim().isNotEmpty
        ? (normalizeStoredHost(entryUrl) ?? normalizeStoredHost(entryDomain))
        : normalizeStoredHost(entryDomain);
    if (storedHost == null || storedHost.isEmpty) return false;
    return storedHost == pageHost;
  }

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
    var setterDesc = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
    var nativeSet = setterDesc && setterDesc.set ? setterDesc.set : null;
    function assignVal(el, val) {
      if (!el) return false;
      if (nativeSet) {
        nativeSet.call(el, val);
      } else {
        el.value = val;
      }
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    }
    function isVisible(el) {
      if (!el || el.disabled || el.readOnly) return false;
      var t = (el.getAttribute('type') || 'text').toLowerCase();
      if (t === 'hidden' || t === 'submit' || t === 'button' || t === 'checkbox' || t === 'radio') return false;
      var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
      if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
      var r = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
      return !r || (r.width > 0 && r.height > 0);
    }
    var passInputs = Array.prototype.slice.call(document.querySelectorAll('input[type="password"]')).filter(isVisible);
    var passEl = passInputs.length > 0 ? passInputs[0] : null;
    var userEl = null;
    var scope = (passEl && passEl.form) ? passEl.form : document;
    var candidates = Array.prototype.slice.call(
      scope.querySelectorAll('input[type="email"], input[type="text"], input[type="tel"], input:not([type])')
    ).filter(isVisible);
    if (candidates.length > 0) {
      if (passEl) {
        var idx = candidates.indexOf(passEl);
        userEl = idx > 0 ? candidates[idx - 1] : candidates[candidates.length - 1];
      } else {
        userEl = candidates[0];
      }
    }
    var filledUser = userEl ? assignVal(userEl, u) : false;
    var filledPass = passEl ? assignVal(passEl, p) : false;
    return { filledUsername: filledUser, filledPassword: filledPass };
  } catch (_) {
    return { filledUsername: false, filledPassword: false };
  }
})();
''';
  }

  static String _stripWww(String host) =>
      host.startsWith('www.') && host.length > 4 ? host.substring(4) : host;
}
