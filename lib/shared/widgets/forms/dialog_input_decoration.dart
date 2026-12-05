import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// The rounded, grey-filled [InputDecoration] used by text fields living
/// inside dialogs (search boxes, comment fields, quantity inputs) — pulled
/// out of half a dozen near-identical inline copies across the app's
/// dialogs so they share one look and one place to change it.
InputDecoration dialogInputDecoration({
  required bool isDark,
  String? hintText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  Color? focusedBorderColor,
}) {
  final focusColor = focusedBorderColor ?? AppColors.primary;
  return InputDecoration(
    hintText: hintText,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: isDark ? Colors.grey[850] : Colors.grey[50],
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    isDense: true,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: focusColor, width: 1.5),
    ),
  );
}
