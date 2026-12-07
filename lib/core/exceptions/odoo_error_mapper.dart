import 'dart:async';
import 'dart:io';

import '../const/required_modules.dart';
import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import '../services/connectivity_service.dart';

/// Maps raw Odoo exceptions to user-friendly messages.
///
/// This is intentionally light-weight and string-based because most errors
/// surface as stringified exceptions from the HTTP layer (werkzeug NotFound,
/// KeyError on model names, etc.).
class OdooErrorMapper {
  /// Shown when a request reached data of a company that isn't selected --
  /// typically right after switching companies.
  static const String companyMessage =
      'This data belongs to a company that is not selected. Choose that '
      'company in the company switcher, or pull down to reload.';

  /// Odoo refused the request because of the selected companies: a company
  /// the user can't use in `allowed_company_ids`, or a record of a company
  /// that isn't selected (the multi-company record rules).
  static bool isCompanyError(Object error) {
    final raw = error.toString().toLowerCase();
    return raw.contains('unauthorized or invalid companies') ||
        raw.contains('access to unauthorized') ||
        raw.contains('multi-company');
  }

  /// The field and model of an "Invalid field" error -- Odoo 17-19 say
  /// `Invalid field 'x' on model 'y'`, Odoo 20 `Invalid field 'x' on 'y'`.
  static ({String field, String model})? invalidField(Object error) {
    final m = RegExp(
      r"Invalid field '([a-zA-Z0-9_]+)' on (?:model )?'([a-zA-Z0-9_.]+)'",
    ).firstMatch(error.toString());
    if (m == null) return null;
    return (field: m.group(1)!, model: m.group(2)!);
  }

  /// A message from [toUserMessage] about a module that isn't installed.
  static bool isModuleMessage(String message) =>
      message.startsWith('Missing Module') ||
      message.startsWith('Required module') ||
      message.contains('not installed');

  /// The connection, not the server, failed.
  static bool isNetworkError(Object error) {
    if (error is NoInternetException ||
        error is ServerUnreachableException ||
        error is SocketException ||
        error is TimeoutException) {
      return true;
    }
    final raw = error.toString();
    return raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection refused') ||
        raw.contains('Connection reset') ||
        raw.contains('ClientException');
  }

  /// Turns [error] into a short message that is safe to show to the user.
  ///
  /// Checks, in order: connectivity failures, company-selection errors, missing fields, missing
  /// models (naming the module to install), 404s, access, authentication, database and session
  /// problems, then the message Odoo itself supplied, and finally a generic fallback.
  static String toUserMessage(Object error) {
    final raw = error.toString();

    // Connectivity and reachability
    if (error is NoInternetException) {
      return 'No internet connection. Please check Wi‑Fi or mobile data and try again.';
    }
    if (error is ServerUnreachableException) {
      return 'Cannot reach the server. Please verify the server URL and your network connection.';
    }
    if (isNetworkError(error)) {
      return 'Cannot reach the server. Please check your connection and try again.';
    }

    // Before the generic access check below: these are AccessErrors too,
    // but about the selected companies, not the user's rights.
    if (isCompanyError(error)) return companyMessage;

    // A field a module adds is missing: that module isn't installed.
    final missing = invalidField(error);
    if (missing != null) {
      final modules = RequiredModules.forField(missing.model, missing.field);
      if (modules != null) {
        return 'Missing Module: ${RequiredModules.notInstalled(modules)}';
      }
      return 'Missing Module: this server has no "${missing.field}" on '
          '${missing.model}. The Odoo module that adds it is not '
          'installed.\n\nPlease ask your administrator to install it.';
    }

    // Common 404 from /web/dataset with KeyError for models
    final modelKeyErr = RegExp(r"KeyError: '([a-zA-Z0-9_.]+)'");
    final match = modelKeyErr.firstMatch(raw);
    if (match != null) {
      final model = match.group(1) ?? '';
      final hint = _moduleHintForModel(model);
      final modules = RequiredModules.forModel(model);
      final message = StringBuffer(
        'Missing Module: The "$model" data model is not available.\n\n',
      );
      if (modules != null) {
        // Name the module and its technical name, so it can be found in Apps.
        message.write(
          'Required module${modules.length > 1 ? 's' : ''} (technical name): '
          '${modules.map((m) => '${m.title} — ${m.technical}').join(', ')}',
        );
      } else if (hint != null) {
        message.write(hint);
      } else {
        message.write(
          'This feature requires a module that is not installed on your Odoo server.',
        );
      }
      message.write(
        '\n\nPlease ask your administrator to install it.',
      );
      return message.toString();
    }

    // Check for model not found in error message
    if (raw.contains('model') &&
        (raw.contains('not found') || raw.contains('does not exist'))) {
      return 'Required module not found. The feature you\'re trying to access requires an Odoo app that is not installed. Please contact your administrator.';
    }

    // werkzeug 404 without explicit KeyError
    if (raw.contains('werkzeug.exceptions.NotFound') ||
        raw.contains('404 Not Found')) {

      return 'Server resource not found. This may indicate:\n'
          '• Missing Odoo modules/apps\n'
          '• Insufficient permissions\n'
          '• Incorrect server configuration\n\n'
          'Please verify your access rights and installed apps.';
    }

    // Access rights / permissions
    if (raw.contains('Access Denied') || raw.contains('AccessError')) {

      return 'Access Denied. You don\'t have permission to access this feature. Please contact your administrator to grant the necessary access rights.';
    }

    // Authentication/session issues
    if (raw.contains('authentication') ||
        (raw.contains('uid') && raw.contains('context'))) {
      return 'Authentication failed or your session is invalid. Please sign in again and retry.';
    }

    // Database errors
    if (raw.contains('database') && raw.contains('not exist')) {

      return 'Database not found. Please verify your database name and server configuration.';
    }

    // Session expired
    if (raw.contains('Session Expired') ||
        raw.contains('SessionExpired') ||
        raw.contains('session_expired')) {
      return 'Your session has expired. Please sign in again.';
    }

    // Anything else Odoo explains itself (a UserError, a ValidationError...):
    // its own message, not a generic one.
    final odooMessage = _odooMessage(error);
    if (odooMessage != null) return odooMessage;

    // Default fallback keeps it short
    return 'Unexpected server error. Please try again or contact support.';
  }

  /// The user-facing text of an Odoo error, when it has one.
  static String? _odooMessage(Object error) {
    if (error is! OdooException) return null;
    final err = error.error;
    if (err is Map) {
      final data = err['data'];
      if (data is Map) {
        final msg = data['message']?.toString().trim() ?? '';
        if (msg.isNotEmpty) return msg;
      }
      final top = err['message']?.toString().trim() ?? '';
      if (top.isNotEmpty && top != 'Odoo Server Error') return top;
    }
    return null;
  }

  /// Returns an explanation of which Odoo app provides [model], or null when the model is unknown.
  ///
  /// Used as a fallback when [RequiredModules] has no entry for the model.
  static String? _moduleHintForModel(String model) {
    switch (model) {
      // Inventory/Stock related
      case 'stock.picking':
      case 'stock.picking.type':
        return '📦 Required App: Inventory (stock)\n'
            'This feature needs the "Inventory" app to manage stock transfers and operations.';

      case 'stock.move':
      case 'stock.move.line':
        return '📦 Required App: Inventory (stock)\n'
            'This feature needs the "Inventory" app to track stock movements.';

      case 'stock.quant':
      case 'stock.location':
      case 'stock.warehouse':
        return '📦 Required App: Inventory (stock)\n'
            'This feature needs the "Inventory" app to manage warehouses and stock quantities.';

      // Product related
      case 'product.product':
      case 'product.template':
        return '🏷️ Required App: Product (Sales/Inventory)\n'
            'This feature needs the "Product" module which comes with Sales or Inventory apps.';

      case 'product.category':
        return '🏷️ Required App: Product\n'
            'This feature needs product categorization which comes with Sales or Inventory apps.';

      // Manufacturing
      case 'mrp.production':
      case 'mrp.bom':
      case 'mrp.workcenter':
        return '🏭 Required App: Manufacturing\n'
            'This feature needs the "Manufacturing" app to manage production orders.';

      // Purchase
      case 'purchase.order':
      case 'purchase.order.line':
        return '🛒 Required App: Purchase\n'
            'This feature needs the "Purchase" app to manage supplier orders.';

      // Sales
      case 'sale.order':
      case 'sale.order.line':
        return '💰 Required App: Sales (sale_management)\n'
            'This feature needs the "Sales" app to manage customer orders.';

      // Accounting
      case 'account.move':
      case 'account.invoice':
        return '💳 Required App: Accounting\n'
            'This feature needs the "Accounting" app to manage invoices and journal entries.';

      // HR/Attendance
      case 'hr.employee':
      case 'hr.attendance':
        return '👥 Required App: Employees (hr) / Attendances (hr_attendance)\n'
            'This feature needs the "Employees" or "Attendances" app.';

      // Partners/Contacts
      case 'res.partner':
        return '👤 Required App: Contacts\n'
            'This feature needs the "Contacts" app (usually installed by default).';

      default:
        return null;
    }
  }

}
