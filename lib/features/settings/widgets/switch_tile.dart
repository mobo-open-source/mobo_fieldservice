import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../shared/widgets/toggles/mobo_toggle.dart';

class SwitchTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<List<dynamic>> icon;
  final bool value;
  final Function(bool)? onChanged;

  const SwitchTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.value,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListTile(
      leading: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: HugeIcon(
            icon: icon,
            color: isDark ? Colors.grey[400]! : Colors.black,
            size: 20,
          ),
        ),
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 16,
          color: isDark ? Colors.white : Colors.black87,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 14,
          color: isDark ? Colors.grey[400] : Colors.grey[600],
          height: 1.3,
        ),
      ),
      trailing: MoboToggle(
        value: value,
        onChanged: onChanged,
      ),
      tileColor: Colors.transparent,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    );
  }
}
