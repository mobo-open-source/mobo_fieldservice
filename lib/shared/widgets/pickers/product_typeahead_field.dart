import '../animations/animations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../../features/tasks/model/task_product_model.dart';
import '../../../features/tasks/services/task_product_service.dart';
import 'mobo_typeahead_field.dart';

/// Product search field — thin wrapper around [MoboTypeaheadField].
class ProductTypeaheadField extends StatelessWidget {
  /// Service used to query products matching the typed text.
  final TaskProductService service;
  /// Currently selected product, or null when nothing is chosen.
  final ProductSuggestion? selectedProduct;
  /// Called when the user picks a product or clears the selection.
  final ValueChanged<ProductSuggestion?> onChanged;
  /// Builds the image URL for the product with the given id.
  final String Function(int id) imageUrlBuilder;
  /// HTTP headers (e.g. session cookie) sent when loading product images.
  final Map<String, String> imageHeaders;
  /// Whether to render with the dark-theme colours.
  final bool isDark;
  /// Placeholder shown while no product is selected.
  final String hintText;
  /// Whether the field is drawn with an outline instead of a filled background.
  final bool outlined;

  const ProductTypeaheadField({
    super.key,
    required this.service,
    required this.selectedProduct,
    required this.onChanged,
    required this.imageUrlBuilder,
    required this.imageHeaders,
    required this.isDark,
    this.hintText = 'Search product...',
    this.outlined = false,
  });

  /// Returns products matching [pattern], trimmed of surrounding whitespace.
  Future<List<ProductSuggestion>> _search(String pattern) =>
      service.searchProducts(pattern.trim());

  /// Builds the circular product image of the given [radius].
  ///
  /// Falls back to a tinted avatar with the product's first letter if the image
  /// fails to load.
  Widget _avatar(ProductSuggestion product, {double radius = 12}) {
    return CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
      imageUrl: imageUrlBuilder(product.id),
      httpHeaders: imageHeaders,
      imageBuilder: (ctx, img) =>
          CircleAvatar(radius: radius, backgroundImage: img),
      placeholder: (ctx, url) => CircleAvatar(radius: radius),
      errorWidget: (ctx, url, err) => CircleAvatar(
        radius: radius,
        backgroundColor: primaryColor.withValues(alpha: 0.12),
        child: Text(
          product.name.isNotEmpty ? product.name[0].toUpperCase() : '?',
          style: TextStyle(
            fontSize: radius - 2,
            fontWeight: FontWeight.w700,
            color: primaryColor,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MoboTypeaheadField<ProductSuggestion>(
      selectedItem: selectedProduct,
      onChanged: onChanged,
      isDark: isDark,
      hintText: hintText,
      outlined: outlined,
      emptyText: 'No products found',
      popupMaxHeight: 240,
      displayText: (p) => p.name,
      compareFn: (a, b) => a.id == b.id,
      suggestionsCallback: _search,
      unselectedLeadingIcon: Icon(
        Icons.inventory_2_outlined,
        size: 17,
        color: isDark ? Colors.white38 : Colors.black38,
      ),
      selectedLeadingBuilder: (product) =>
          Padding(padding: const EdgeInsets.all(9), child: _avatar(product)),
      itemBuilder: (ctx, product) => _ProductTile(
        product: product,
        isDark: isDark,
        imageUrl: imageUrlBuilder(product.id),
        imageHeaders: imageHeaders,
      ),
    );
  }
}

/// One row in the suggestion list: product image, name, unit of measure and list price.
class _ProductTile extends StatelessWidget {
  /// Product suggestion rendered by this tile.
  final ProductSuggestion product;
  /// Whether to render with the dark-theme colours.
  final bool isDark;
  /// URL of the product image shown as the leading avatar.
  final String imageUrl;
  /// HTTP headers sent when loading [imageUrl].
  final Map<String, String> imageHeaders;

  const _ProductTile({
    required this.product,
    required this.isDark,
    required this.imageUrl,
    required this.imageHeaders,
  });

  @override
  Widget build(BuildContext context) {
    final initial = product.name.isNotEmpty
        ? product.name[0].toUpperCase()
        : '?';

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
        imageBuilder: (ctx, img) =>
            CircleAvatar(radius: 14, backgroundImage: img),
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
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: primaryColor,
            ),
          ),
        ),
      ),
      title: Text(
        product.name,
        // Two lines: the variant ("White, XS") is the end of the name, and
        // is what tells the variants of one product apart.
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white : Colors.black87,
        ),
      ),
      subtitle: product.uomName.isNotEmpty
          ? Text(
              product.uomName,
              style: TextStyle(
                fontSize: 11,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            )
          : null,
      trailing: Text(
        product.listPrice.toStringAsFixed(2),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white54 : Colors.black54,
        ),
      ),
    );
  }
}
