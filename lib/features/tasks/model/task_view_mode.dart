import 'package:flutter/material.dart';

/// How the Task tab lays its records out. Kanban is Odoo's own default for
/// Field Service ("My Tasks" opens as a board), so it is what the app opens
/// with; the list is one switch away.
///
/// Icons are the ones mobo_crm uses for the same two views, so the selector
/// reads identically across the Mobo apps.
enum TaskViewMode { kanban, list }

/// Display helpers for [TaskViewMode].
extension TaskViewModeX on TaskViewMode {
  /// Text shown in the view selector.
  String get label {
    switch (this) {
      case TaskViewMode.kanban:
        return 'Kanban';
      case TaskViewMode.list:
        return 'List';
    }
  }

  /// Icon shown in the view selector.
  IconData get icon {
    switch (this) {
      case TaskViewMode.kanban:
        return Icons.view_kanban;
      case TaskViewMode.list:
        return Icons.menu;
    }
  }
}
