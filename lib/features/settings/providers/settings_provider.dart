import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/odoo_session_manager.dart';

/// Holds user preferences (dark mode, notifications, reduced motion) and the
/// Language and Region data for the settings screen.
///
/// Preferences and the cached language, currency and timezone lists are stored in
/// `SharedPreferences`; the lists are refreshed from Odoo with built-in fallbacks
/// when offline.
class SettingsProvider extends ChangeNotifier {
  /// True while a cache clear is in progress.
  bool _isLoading = false;
  /// Message of the last failed operation, or null.
  String? _error;

  /// Loading states for Language & Region
  bool _isLoadingLanguages = false;
  bool _isLoadingCurrencies = false;
  bool _isLoadingTimezones = false;

  ///Current settings
  bool _isDarkMode = false;
  bool _enableNotifications = true;
  bool _reduceMotion = false;
  double _cacheSize = 0.0;

  /// Language & Region data
  List<Map<String, dynamic>> _availableLanguages = [];
  List<Map<String, dynamic>> _availableCurrencies = [];
  List<Map<String, dynamic>> _availableTimezones = [];

  /// When the language list was last fetched from Odoo.
  DateTime? _languagesUpdatedAt;
  /// When the currency list was last fetched from Odoo.
  DateTime? _currenciesUpdatedAt;
  /// When the timezone list was last fetched from Odoo.
  DateTime? _timezonesUpdatedAt;

  /// Selected language code (an Odoo `res.lang` code such as `en_US`).
  String _selectedLanguage = 'en_US';
  /// Selected currency name (ISO code such as `USD`).
  String _selectedCurrency = 'USD';
  /// Selected timezone identifier (such as `UTC`).
  String _selectedTimezone = 'UTC';

  /// Getters
  bool get isLoading => _isLoading;
  /// Message of the last failed operation, or null when there was none.
  String? get error => _error;
  bool get isDarkMode => _isDarkMode;
  bool get enableNotifications => _enableNotifications;
  bool get reduceMotion => _reduceMotion;
  double get cacheSize => _cacheSize;

  /// Language & Region getters
  bool get isLoadingLanguages => _isLoadingLanguages;
  bool get isLoadingCurrencies => _isLoadingCurrencies;
  bool get isLoadingTimezones => _isLoadingTimezones;

  List<Map<String, dynamic>> get availableLanguages => _availableLanguages;
  List<Map<String, dynamic>> get availableCurrencies => _availableCurrencies;
  List<Map<String, dynamic>> get availableTimezones => _availableTimezones;

  DateTime? get languagesUpdatedAt => _languagesUpdatedAt;
  DateTime? get currenciesUpdatedAt => _currenciesUpdatedAt;
  DateTime? get timezonesUpdatedAt => _timezonesUpdatedAt;

  String get selectedLanguage => _selectedLanguage;
  String get selectedCurrency => _selectedCurrency;
  String get selectedTimezone => _selectedTimezone;

  /// Loads the stored settings, then starts refreshing the Language and Region
  /// lists from Odoo in the background without awaiting them.
  Future<void> initialize() async {
    await loadLocalSettings();
    // Fetch Language & Region data in background
    fetchAllLanguageRegionData();
  }

  /// Restores preferences, selections, cached option lists and their timestamps
  /// from `SharedPreferences`, then notifies listeners.
  ///
  /// Corrupt cached lists are ignored. On failure [error] is set.
  Future<void> loadLocalSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enableNotifications = prefs.getBool('enable_notifications') ?? true;
      _reduceMotion = prefs.getBool('reduce_motion') ?? false;
      _isDarkMode = prefs.getBool('dark_mode') ?? false;

      // Load Language & Region settings
      _selectedLanguage = prefs.getString('selected_language') ?? 'en_US';
      _selectedCurrency = prefs.getString('selected_currency') ?? 'USD';
      _selectedTimezone = prefs.getString('selected_timezone') ?? 'UTC';

      // Load cached data
      final cachedLangs = prefs.getString('available_languages');
      final cachedCurrencies = prefs.getString('available_currencies');
      final cachedTimezones = prefs.getString('available_timezones');

      if (cachedLangs != null && cachedLangs.isNotEmpty) {
        try {
          _availableLanguages = List<Map<String, dynamic>>.from(
            jsonDecode(cachedLangs),
          );
        } catch (_) {}
      }
      if (cachedCurrencies != null && cachedCurrencies.isNotEmpty) {
        try {
          _availableCurrencies = List<Map<String, dynamic>>.from(
            jsonDecode(cachedCurrencies),
          );
        } catch (_) {}
      }
      if (cachedTimezones != null && cachedTimezones.isNotEmpty) {
        try {
          _availableTimezones = List<Map<String, dynamic>>.from(
            jsonDecode(cachedTimezones),
          );
        } catch (_) {}
      }

      // Load timestamps
      final langsTs = prefs.getInt('langs_updated_at');
      final currsTs = prefs.getInt('currs_updated_at');
      final tzTs = prefs.getInt('tz_updated_at');

      if (langsTs != null && langsTs > 0) {
        _languagesUpdatedAt = DateTime.fromMillisecondsSinceEpoch(langsTs);
      }
      if (currsTs != null && currsTs > 0) {
        _currenciesUpdatedAt = DateTime.fromMillisecondsSinceEpoch(currsTs);
      }
      if (tzTs != null && tzTs > 0) {
        _timezonesUpdatedAt = DateTime.fromMillisecondsSinceEpoch(tzTs);
      }

      notifyListeners();
    } catch (e) {
      _error = 'Failed to load settings: $e';
      notifyListeners();
    }
  }

  /// Persists preferences, selections, cached option lists and their timestamps to
  /// `SharedPreferences`. Failures are recorded in [error] and not thrown.
  Future<void> saveLocalSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('enable_notifications', _enableNotifications);
      await prefs.setBool('reduce_motion', _reduceMotion);
      await prefs.setBool('dark_mode', _isDarkMode);

      // Save Language & Region settings
      await prefs.setString('selected_language', _selectedLanguage);
      await prefs.setString('selected_currency', _selectedCurrency);
      await prefs.setString('selected_timezone', _selectedTimezone);

      // Save cached data
      await prefs.setString(
        'available_languages',
        jsonEncode(_availableLanguages),
      );
      await prefs.setString(
        'available_currencies',
        jsonEncode(_availableCurrencies),
      );
      await prefs.setString(
        'available_timezones',
        jsonEncode(_availableTimezones),
      );

      // Save timestamps
      if (_languagesUpdatedAt != null) {
        await prefs.setInt(
          'langs_updated_at',
          _languagesUpdatedAt!.millisecondsSinceEpoch,
        );
      }
      if (_currenciesUpdatedAt != null) {
        await prefs.setInt(
          'currs_updated_at',
          _currenciesUpdatedAt!.millisecondsSinceEpoch,
        );
      }
      if (_timezonesUpdatedAt != null) {
        await prefs.setInt(
          'tz_updated_at',
          _timezonesUpdatedAt!.millisecondsSinceEpoch,
        );
      }
    } catch (e) {
      _error = 'Failed to save settings: $e';
    }
  }

  /// Stores the dark mode flag and notifies listeners.
  Future<void> updateDarkMode(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('dark_mode', value);
      _isDarkMode = value;
      notifyListeners();
    } catch (e) {
      _error = 'Failed to update dark mode: $e';
      notifyListeners();
    }
  }

  /// Stores the notifications-enabled flag and notifies listeners.
  Future<void> updateNotifications(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('enable_notifications', value);
      _enableNotifications = value;
      notifyListeners();
    } catch (e) {
      _error = 'Failed to update notifications: $e';
      notifyListeners();
    }
  }

  /// Stores the reduce-motion flag and notifies listeners.
  Future<void> updateReduceMotion(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('reduce_motion', value);
      _reduceMotion = value;
      notifyListeners();
    } catch (e) {
      _error = 'Failed to update reduce motion: $e';
      notifyListeners();
    }
  }

  /// Fetch all Language & Region data
  Future<void> fetchAllLanguageRegionData() async {
    await Future.wait([
      fetchAvailableLanguages(),
      fetchAvailableCurrencies(),
      fetchAvailableTimezones(),
    ]);
  }

  /// Fetch available languages from Odoo
  Future<void> fetchAvailableLanguages({bool markManual = false}) async {
    _isLoadingLanguages = true;
    notifyListeners();

    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.lang',
        'method': 'search_read',
        'args': [
          [
            ['active', '=', true],
          ],
          ['code', 'name', 'iso_code', 'direction'],
        ],
        'kwargs': {'order': 'name'},
      });

      if (result != null) {
        _availableLanguages = List<Map<String, dynamic>>.from(result);
        _languagesUpdatedAt = DateTime.now();
        await saveLocalSettings();
      }
    } catch (e) {
      // Fallback to defaults
      if (_availableLanguages.isEmpty) {
        _availableLanguages = [
          {'code': 'en_US', 'name': 'English (US)'},
          {'code': 'es_ES', 'name': 'Spanish'},
          {'code': 'fr_FR', 'name': 'French'},
          {'code': 'de_DE', 'name': 'German'},
          {'code': 'ar_001', 'name': 'Arabic'},
        ];
      }
    } finally {
      _isLoadingLanguages = false;
      notifyListeners();
    }
  }

  /// Fetch available currencies from Odoo
  Future<void> fetchAvailableCurrencies({bool markManual = false}) async {
    _isLoadingCurrencies = true;
    notifyListeners();

    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.currency',
        'method': 'search_read',
        'args': [
          [
            ['active', '=', true],
          ],
          ['name', 'full_name', 'symbol', 'position'],
        ],
        'kwargs': {'order': 'name'},
      });

      if (result != null) {
        _availableCurrencies = List<Map<String, dynamic>>.from(result);
        _currenciesUpdatedAt = DateTime.now();
        await saveLocalSettings();
      }
    } catch (e) {
      // Fallback to defaults
      if (_availableCurrencies.isEmpty) {
        _availableCurrencies = [
          {'name': 'USD', 'full_name': 'US Dollar', 'symbol': '\$'},
          {'name': 'EUR', 'full_name': 'Euro', 'symbol': '€'},
          {'name': 'GBP', 'full_name': 'British Pound', 'symbol': '£'},
          {'name': 'INR', 'full_name': 'Indian Rupee', 'symbol': '₹'},
        ];
      }
    } finally {
      _isLoadingCurrencies = false;
      notifyListeners();
    }
  }

  /// Fetch available timezones from Odoo
  Future<void> fetchAvailableTimezones({bool markManual = false}) async {
    _isLoadingTimezones = true;
    notifyListeners();

    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'fields_get',
        'args': [
          ['tz'],
        ],
        'kwargs': {
          'attributes': ['selection', 'string'],
        },
      });

      final tzField = (result != null)
          ? result['tz'] as Map<String, dynamic>?
          : null;
      final selection = tzField != null
          ? tzField['selection'] as List<dynamic>?
          : null;

      if (selection != null && selection.isNotEmpty) {
        _availableTimezones = selection.map<Map<String, dynamic>>((item) {
          if (item is List && item.length >= 2) {
            return {'code': item[0].toString(), 'name': item[1].toString()};
          }
          return {'code': item.toString(), 'name': item.toString()};
        }).toList();
        _timezonesUpdatedAt = DateTime.now();
        await saveLocalSettings();
      }
    } catch (e) {
      // Fallback to defaults
      if (_availableTimezones.isEmpty) {
        _availableTimezones = [
          {'code': 'UTC', 'name': 'UTC'},
          {'code': 'America/New_York', 'name': 'Eastern Time (US & Canada)'},
          {'code': 'Europe/London', 'name': 'London'},
          {'code': 'Asia/Kolkata', 'name': 'Mumbai, Kolkata, New Delhi'},
        ];
      }
    } finally {
      _isLoadingTimezones = false;
      notifyListeners();
    }
  }

  /// Update language in Odoo
  Future<void> updateLanguage(String value) async {
    await updateUserPreferences(language: value);
  }

  /// Update currency (local only)
  Future<void> updateCurrency(String value) async {
    _selectedCurrency = value;
    await saveLocalSettings();
    notifyListeners();
  }

  /// Update timezone in Odoo
  Future<void> updateTimezone(String value) async {
    await updateUserPreferences(timezone: value);
  }

  /// Update user preferences in Odoo
  Future<void> updateUserPreferences({
    String? language,
    String? timezone,
  }) async {
    _error = null;
    try {
      final session = await OdooSessionManager.getCurrentSession();

      if (session == null) {
        throw Exception('No active session');
      }

      final updateData = <String, dynamic>{};
      if (language != null) updateData['lang'] = language;
      if (timezone != null) updateData['tz'] = timezone;

      if (updateData.isNotEmpty) {
        await OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'write',
          'args': [
            [session.userId],
            updateData,
          ],
          'kwargs': {},
        });

        if (language != null) _selectedLanguage = language;
        if (timezone != null) _selectedTimezone = timezone;

        await saveLocalSettings();
        notifyListeners();
      }
    } catch (e) {
      _error = 'Failed to update user preferences: $e';
      rethrow;
    }
  }

  /// Display name helpers
  String getLanguageDisplayName(String code) {
    final language = _availableLanguages.firstWhere(
      (lang) => lang['code'] == code,
      orElse: () => {'name': code},
    );
    return language['name'] ?? code;
  }

  /// Returns the full name of the currency with ISO name [code], or [code] itself
  /// when it is not in the loaded list.
  String getCurrencyDisplayName(String code) {
    final currency = _availableCurrencies.firstWhere(
      (curr) => curr['name'] == code,
      orElse: () => {'full_name': code},
    );
    return currency['full_name'] ?? code;
  }

  /// Returns the display name of the timezone with identifier [code], or [code]
  /// itself when it is not in the loaded list.
  String getTimezoneDisplayName(String code) {
    final timezone = _availableTimezones.firstWhere(
      (tz) => tz['code'] == code,
      orElse: () => {'name': code},
    );
    return timezone['name'] ?? code;
  }

  /// Placeholder that resets the reported cache size to zero and notifies
  /// listeners; no real size is measured yet.
  Future<void> calculateCacheSize() async {
    // Placeholder for cache size calculation
    _cacheSize = 0.0;
    notifyListeners();
  }

  /// Clears locally stored data while keeping the user's preferences.
  ///
  /// Runs [onClearProviderCaches] first, then removes every `SharedPreferences` key
  /// except dark mode, notifications, reduce motion, the selected language,
  /// currency and timezone, and the database last signed into on each
  /// server. Failures are recorded in [error].
  Future<void> clearCache({Function? onClearProviderCaches}) async {
    try {
      _isLoading = true;
      notifyListeners();

      if (onClearProviderCaches != null) {
        await onClearProviderCaches();
      }

      final prefs = await SharedPreferences.getInstance();
      final keysToKeep = [
        'dark_mode',
        'enable_notifications',
        'reduce_motion',
        'selected_language',
        'selected_currency',
        'selected_timezone',
        // The database last signed into per server: it outlives a cache
        // clear, as it outlives logout.
        'odoo_server_database_remembered',
      ];
      final allKeys = prefs.getKeys();

      for (final key in allKeys) {
        if (!keysToKeep.contains(key)) {
          await prefs.remove(key);
        }
      }

      _cacheSize = 0.0;
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _error = 'Failed to clear cache: $e';
      _isLoading = false;
      notifyListeners();
    }
  }
}
