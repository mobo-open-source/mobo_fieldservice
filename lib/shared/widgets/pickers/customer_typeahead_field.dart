import '../animations/animations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../../core/services/device_user_agent.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../features/tasks/services/task_service.dart';
import 'mobo_typeahead_field.dart';

/// Customer/partner search field — thin wrapper around [MoboTypeaheadField]
/// supplying its own session-scoped avatar URL/headers and tile rendering.
///
/// Empty search text is passed straight through to [TaskService.fetchCustomers],
/// which already treats it as "no filter" and returns the full customer list.
class CustomerTypeaheadField extends StatefulWidget {
  final Map<String, dynamic>? selectedCustomer;
  final ValueChanged<Map<String, dynamic>?> onChanged;
  final bool isDark;
  final String hintText;

  const CustomerTypeaheadField({
    super.key,
    required this.selectedCustomer,
    required this.onChanged,
    required this.isDark,
    this.hintText = 'Search customer...',
  });

  @override
  State<CustomerTypeaheadField> createState() =>
      _CustomerTypeaheadFieldState();
}

/// State for [CustomerTypeaheadField]; holds the server URL and session cookie
/// needed to load customer avatars.
class _CustomerTypeaheadFieldState extends State<CustomerTypeaheadField> {
  final _service = TaskService();
  String _serverUrl = '';
  String _sessionCookie = '';

  /// Starts loading the current Odoo session for avatar requests.
  @override
  void initState() {
    super.initState();
    _initSession();
  }

  /// Reads the current session and stores its normalised server URL and session
  /// id, used to build authenticated avatar image requests.
  Future<void> _initSession() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (!mounted || session == null) return;
    setState(() {
      _serverUrl = session.serverUrl.trimRight().replaceAll(RegExp(r'/$'), '');
      _sessionCookie = session.sessionId;
    });
  }

  /// Returns the URL of the avatar image of the customer (partner) with [id].
  String _customerImageUrl(int id) =>
      '$_serverUrl/web/image/res.partner/$id/image_128';

  /// The session cookie header for avatar requests (empty before the session
  /// is loaded).
  Map<String, String> get _imageHeaders => _sessionCookie.isNotEmpty
      ? {
          'Cookie': 'session_id=$_sessionCookie',
          ...OdooSessionManager.skipSessionRotationHeader,
          'User-Agent': DeviceUserAgent.value,
        }
      : {};

  /// Builds a circular avatar for [customer], falling back to a tinted initial
  /// when the image cannot be loaded.
  Widget _avatar(Map<String, dynamic> customer, {double radius = 11}) {
    final name = customer['name']?.toString() ?? '';
    return CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
      imageUrl: _customerImageUrl((customer['id'] as num).toInt()),
      httpHeaders: _imageHeaders,
      imageBuilder: (ctx, img) => CircleAvatar(radius: radius, backgroundImage: img),
      placeholder: (ctx, url) => CircleAvatar(radius: radius),
      errorWidget: (ctx, url, err) => CircleAvatar(
        radius: radius,
        backgroundColor: primaryColor.withValues(alpha: 0.13),
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: TextStyle(
              fontSize: radius - 1, fontWeight: FontWeight.w700, color: primaryColor),
        ),
      ),
    );
  }

  /// Builds the [MoboTypeaheadField] wired to customer search, avatars and
  /// compare-by-id selection.
  @override
  Widget build(BuildContext context) {
    return MoboTypeaheadField<Map<String, dynamic>>(
      selectedItem: widget.selectedCustomer,
      onChanged: widget.onChanged,
      isDark: widget.isDark,
      hintText: widget.hintText,
      emptyText: 'No customers found',
      popupMaxHeight: 240,
      displayText: (c) => c['name']?.toString() ?? '',
      // Each search is a fresh RPC call returning brand-new Map instances,
      // so the previously-selected customer never equals any of them by
      // reference — compare by id instead.
      compareFn: (a, b) => a['id'] == b['id'],
      suggestionsCallback: (pattern) => _service.fetchCustomers(search: pattern),
      unselectedLeadingIcon: Icon(Icons.person_outline_rounded,
          size: 17, color: widget.isDark ? Colors.white38 : Colors.black38),
      selectedLeadingBuilder: (customer) =>
          Padding(padding: const EdgeInsets.all(10), child: _avatar(customer)),
      itemBuilder: (ctx, customer) => _CustomerTile(
        customer: customer,
        isDark: widget.isDark,
        imageUrl: _customerImageUrl((customer['id'] as num).toInt()),
        imageHeaders: _imageHeaders,
      ),
    );
  }
}

/// Suggestion row for one customer: avatar, name and phone (when set).
class _CustomerTile extends StatelessWidget {
  final Map<String, dynamic> customer;
  final bool isDark;
  final String imageUrl;
  final Map<String, String> imageHeaders;

  const _CustomerTile({
    required this.customer,
    required this.isDark,
    required this.imageUrl,
    required this.imageHeaders,
  });

  /// Builds the list tile, treating non-string values (Odoo's `false`) as empty.
  @override
  Widget build(BuildContext context) {
    // Odoo returns `false` (not null) for an empty field, so a plain
    // `?.toString() ?? ''` would render the literal text "false".
    final name = customer['name'] is String ? customer['name'] as String : '';
    final phone = customer['phone'] is String ? customer['phone'] as String : '';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
        imageUrl: imageUrl,
        httpHeaders: imageHeaders,
        width: 28,
        height: 28,
        imageBuilder: (ctx, img) => CircleAvatar(radius: 14, backgroundImage: img),
        placeholder: (ctx, url) => Shimmer.fromColors(
          baseColor: isDark ? Colors.grey[700]! : Colors.grey[300]!,
          highlightColor: isDark ? Colors.grey[600]! : Colors.grey[100]!,
          child: const CircleAvatar(radius: 14),
        ),
        errorWidget: (ctx, url, err) => CircleAvatar(
          radius: 14,
          backgroundColor: primaryColor.withValues(alpha: 0.13),
          child: Text(
            initial,
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w700, color: primaryColor),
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
      subtitle: phone.isNotEmpty
          ? Text(phone,
              style: TextStyle(
                  fontSize: 11, color: isDark ? Colors.white54 : Colors.black45))
          : null,
    );
  }
}
