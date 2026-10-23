import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/snackbars/custom_snackbar.dart';

/// Hands a customer's phone number to the dialer and their address to
/// Google Maps navigation.
class ContactLauncher {
  const ContactLauncher._();

  /// Keeps only what a dialer understands: digits and a leading "+"
  /// (spaces, dashes and brackets from Odoo's formatted numbers are dropped).
  static String cleanPhone(String raw) {
    final trimmed = raw.trim();
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    return trimmed.startsWith('+') ? '+$digits' : digits;
  }

  /// Opens the phone's dialer with [phone] filled in (it does not place the
  /// call by itself, so the technician confirms it).
  static Future<void> dial(BuildContext context, String phone) async {
    final number = cleanPhone(phone);
    if (number.isEmpty) {
      CustomSnackbar.showInfo(context, 'This customer has no phone number.');
      return;
    }
    var ok = false;
    try {
      ok = await launchUrl(Uri(scheme: 'tel', path: number));
    } catch (_) {}
    if (!ok && context.mounted) {
      CustomSnackbar.showError(context, 'Could not open the phone dialer.');
    }
  }

  /// Starts turn-by-turn navigation to [address] in Google Maps. Falls back
  /// to Maps' directions link (opens the Maps app, or the browser if the app
  /// isn't installed).
  static Future<void> navigate(BuildContext context, String address) async {
    final destination = address.trim();
    if (destination.isEmpty) {
      CustomSnackbar.showInfo(context, 'This visit has no address to navigate to.');
      return;
    }
    final q = Uri.encodeComponent(destination);
    var ok = false;

    // Android: Google Maps' own navigation intent starts straight away.
    if (Platform.isAndroid) {
      try {
        ok = await launchUrl(
          Uri.parse('google.navigation:q=$q&mode=d'),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {}
    }

    if (!ok) {
      try {
        ok = await launchUrl(
          Uri.parse(
            'https://www.google.com/maps/dir/?api=1&destination=$q&travelmode=driving',
          ),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {}
    }

    if (!ok && context.mounted) {
      CustomSnackbar.showError(context, 'Could not open Google Maps.');
    }
  }
}
