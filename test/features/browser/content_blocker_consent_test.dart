import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/data/services/content_blocker_service.dart';

void main() {
  const consentHooks = [
    'cookie-banner',
    'cookie-notice',
    'cookie-consent',
    'cc-window',
    'cookies-popup',
    'cookie-law',
    'eu-cookie',
    'gdpr-cookie',
    'cookie-bar',
    'onetrust-consent-sdk',
    'onetrust-banner-sdk',
    'optanon-alert-box-wrapper',
    'cybotcookiebotdialog',
    'qc-cmp2-container',
    'qc-cmp-ui-container',
    'didomi-popup',
    'didomi-notice',
    'truste_box_overlay',
    'truste_overlay',
    'truste-consent-track',
    'consent-banner',
    'gdpr-banner',
    'cookie-wall',
  ];
  const sharedAnnoyances = [
    '.newsletter-popup',
    '.subscribe-popup',
    '.email-popup',
    '.signup-popup',
    '.app-download-banner',
    '.app-promo',
    '.mobile-app-banner',
  ];
  const scriptOnlyAnnoyances = [
    '.survey-popup',
    '.feedback-popup',
    '.rating-popup',
    '.review-popup',
  ];

  void expectConsentPreserved(String output) {
    final normalized = output.toLowerCase();
    final matchedHooks = consentHooks.where(normalized.contains).toList();
    expect(matchedHooks, isEmpty, reason: 'Let the page keep its consent UI.');
  }

  test('the injected script leaves legitimate consent controls alone', () {
    final script = ContentBlockerService().fullUserScript;
    expectConsentPreserved(script);
    for (final selector in [...sharedAnnoyances, ...scriptOnlyAnnoyances]) {
      expect(script, contains(selector));
    }
  });

  test('the cosmetic stylesheet leaves legitimate consent controls alone', () {
    final css = ContentBlockerService().getBlockingCss();
    expectConsentPreserved(css);
    for (final selector in sharedAnnoyances) {
      expect(css, contains(selector));
    }
    for (final selector in scriptOnlyAnnoyances) {
      expect(css, isNot(contains(selector)));
    }
  });

  test('the annoyance toggle leaves ad and tracker filtering independent', () {
    final blocker = ContentBlockerService()..blockAnnoyances = false;
    for (final output in [blocker.fullUserScript, blocker.getBlockingCss()]) {
      for (final selector in [...sharedAnnoyances, ...scriptOnlyAnnoyances]) {
        expect(output, isNot(contains(selector)));
      }
      expect(output, contains('ins.adsbygoogle'));
      expect(output, contains('analytics'));
    }
  });
}
