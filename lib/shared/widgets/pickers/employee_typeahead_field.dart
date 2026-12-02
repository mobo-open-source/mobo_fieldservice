import '../animations/animations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'mobo_typeahead_field.dart';

/// Employee search field — thin wrapper around [MoboTypeaheadField]. The
/// employee list is already fully loaded by the caller, so filtering here is
/// a local client-side match rather than another network round-trip.
class EmployeeTypeaheadField extends StatelessWidget {
  final List<Map<String, dynamic>> employees;
  final Map<String, dynamic>? selectedEmployee;
  final ValueChanged<Map<String, dynamic>?> onChanged;
  final String Function(int id) imageUrlBuilder;
  final Map<String, String> imageHeaders;
  final bool isDark;
  final String hintText;

  const EmployeeTypeaheadField({
    super.key,
    required this.employees,
    required this.selectedEmployee,
    required this.onChanged,
    required this.imageUrlBuilder,
    required this.imageHeaders,
    required this.isDark,
    this.hintText = 'Search employee...',
  });

  /// Filters [employees] locally by a case-insensitive match of [pattern] on the
  /// name; an empty pattern returns everyone.
  Future<List<Map<String, dynamic>>> _search(String pattern) async {
    final term = pattern.trim().toLowerCase();
    if (term.isEmpty) return employees;
    return employees
        .where((e) =>
            (e['name']?.toString() ?? '').toLowerCase().contains(term))
        .toList();
  }

  /// Builds a circular avatar for [employee], falling back to a tinted initial
  /// when the image cannot be loaded.
  Widget _avatar(Map<String, dynamic> employee, {double radius = 12}) {
    final name = employee['name']?.toString() ?? '';
    return CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
      imageUrl: imageUrlBuilder((employee['id'] as num).toInt()),
      httpHeaders: imageHeaders,
      imageBuilder: (ctx, img) => CircleAvatar(radius: radius, backgroundImage: img),
      placeholder: (ctx, url) => CircleAvatar(radius: radius),
      errorWidget: (ctx, url, err) => CircleAvatar(
        radius: radius,
        backgroundColor: primaryColor.withValues(alpha: 0.12),
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: TextStyle(
              fontSize: radius - 2, fontWeight: FontWeight.w700, color: primaryColor),
        ),
      ),
    );
  }

  /// Builds the [MoboTypeaheadField] wired to local employee search, avatars and
  /// compare-by-id selection.
  @override
  Widget build(BuildContext context) {
    return MoboTypeaheadField<Map<String, dynamic>>(
      selectedItem: selectedEmployee,
      onChanged: onChanged,
      isDark: isDark,
      hintText: hintText,
      emptyText: 'No employees found',
      displayText: (e) => e['name']?.toString() ?? '',
      compareFn: (a, b) => a['id'] == b['id'],
      suggestionsCallback: _search,
      unselectedLeadingIcon: Icon(Icons.person_outline_rounded,
          size: 17, color: isDark ? Colors.white38 : Colors.black38),
      selectedLeadingBuilder: (employee) =>
          Padding(padding: const EdgeInsets.all(9), child: _avatar(employee)),
      itemBuilder: (ctx, emp) => _EmployeeTile(
        employee: emp,
        isDark: isDark,
        imageUrl: imageUrlBuilder((emp['id'] as num).toInt()),
        imageHeaders: imageHeaders,
      ),
    );
  }
}

/// Suggestion row for one employee: avatar and name.
class _EmployeeTile extends StatelessWidget {
  final Map<String, dynamic> employee;
  final bool isDark;
  final String imageUrl;
  final Map<String, String> imageHeaders;

  const _EmployeeTile({
    required this.employee,
    required this.isDark,
    required this.imageUrl,
    required this.imageHeaders,
  });

  /// Builds the list tile with the employee's avatar and name.
  @override
  Widget build(BuildContext context) {
    final name = employee['name']?.toString() ?? '';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
        imageUrl: imageUrl,
        httpHeaders: imageHeaders,
        width: 32,
        height: 32,
        imageBuilder: (ctx, img) =>
            CircleAvatar(radius: 16, backgroundImage: img),
        placeholder: (ctx, url) => Shimmer.fromColors(
          baseColor: isDark ? Colors.grey[700]! : Colors.grey[300]!,
          highlightColor: isDark ? Colors.grey[600]! : Colors.grey[100]!,
          child: const CircleAvatar(radius: 16),
        ),
        errorWidget: (ctx, url, err) => CircleAvatar(
          radius: 16,
          backgroundColor: primaryColor.withValues(alpha: 0.12),
          child: Text(
            initial,
            style: const TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: primaryColor),
          ),
        ),
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: isDark ? Colors.white : Colors.black87),
      ),
    );
  }
}
