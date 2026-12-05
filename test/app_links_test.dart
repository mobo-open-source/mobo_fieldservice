import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/settings/pages/in_app_web_page.dart';

/// Settings links: which ones are web pages, and what is said when a device
/// has nothing to open one of the others.
void main() {
  test('http and https are web pages (they can open inside the app)', () {
    expect(AppLinks.isWeb(Uri.parse('https://www.odoo.com/documentation')), isTrue);
    expect(AppLinks.isWeb(Uri.parse('http://example.com')), isTrue);
  });

  test('e-mail, phone and other links are not web pages', () {
    expect(AppLinks.isWeb(Uri.parse('mailto:info@cybrosys.com')), isFalse);
    expect(AppLinks.isWeb(Uri.parse('tel:+911234567890')), isFalse);
    expect(AppLinks.isWeb(Uri.parse('market://details?id=x')), isFalse);
  });

  test('a device without a mail or phone app is told which one', () {
    expect(
      AppLinks.failureMessage(Uri.parse('mailto:info@cybrosys.com')),
      'No email app found on this device.',
    );
    expect(
      AppLinks.failureMessage(Uri.parse('tel:+911234567890')),
      'No phone app found on this device.',
    );
    expect(
      AppLinks.failureMessage(Uri.parse('market://details?id=x')),
      'No app available to open this link.',
    );
  });
}
