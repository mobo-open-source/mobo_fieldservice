import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds the light/dark theme choice and persists it in shared preferences under `dark_mode`.
class ThemeProvider extends ChangeNotifier {
  /// Whether dark mode is currently on; defaults to light until the saved value loads.
  bool _isDarkMode = false;

  /// Whether dark mode is currently on.
  bool get isDarkMode => _isDarkMode;
  /// The [ThemeMode] to give to `MaterialApp`, derived from [isDarkMode].
  ThemeMode get themeMode => _isDarkMode ? ThemeMode.dark : ThemeMode.light;

  /// Creates the provider and starts loading the saved theme choice.
  ThemeProvider() {
    _loadTheme();
  }

  /// Reads the saved dark-mode flag from shared preferences and notifies listeners.
  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool('dark_mode') ?? false;
    notifyListeners();
  }

  /// Flips between light and dark mode, saves the choice and notifies listeners.
  Future<void> toggleTheme() async {
    _isDarkMode = !_isDarkMode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', _isDarkMode);
    notifyListeners();
  }

  /// Sets dark mode to [isDark], saves the choice and notifies listeners.
  Future<void> setDarkMode(bool isDark) async {
    _isDarkMode = isDark;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', _isDarkMode);
    notifyListeners();
  }
}
