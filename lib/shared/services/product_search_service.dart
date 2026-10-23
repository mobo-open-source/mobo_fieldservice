import 'package:mobo_feild_service/core/utils/odoo_binary_normalizer.dart';
import 'package:flutter/foundation.dart';
import '../../core/services/dropdown_cache_service.dart';
import '../../core/services/odoo_session_manager.dart';

/// Service for fetching products with pagination and search
/// Used by ProductSelectorBottomSheet for API-based product loading
class ProductSearchService {
  /// Fetch products from Odoo with pagination and search.
  /// Falls back to the local [DropdownCacheService] when Odoo is unreachable.
  Future<List<Map<String, dynamic>>> fetchProducts({
    String? searchQuery,
    int limit = 20,
    int offset = 0,
    bool storableOnly = true,
  }) async {
    try {
      final client = await OdooSessionManager.getClient();
      final server = client!.sessionId!.serverVersion;

      List<dynamic> domain = [];
      if (searchQuery != null && searchQuery.isNotEmpty) {
        domain.add('|');
        domain.add(['name', 'ilike', searchQuery]);
        domain.add('|');
        domain.add(['default_code', 'ilike', searchQuery]);
        domain.add(['barcode', 'ilike', searchQuery]);
      }
      if (!server.contains("17")) domain.add(['is_storable', '=', true]);
      if (server.contains("17")) domain.add(['type', 'in', ['product']]);

      final result = await client.callKw({
        'model': 'product.product',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'display_name',
            'default_code',
            'barcode',
            'uom_id',
            'qty_available',
            'virtual_available',
            'type',
            'list_price',
            'standard_price',
            'categ_id',
            'image_128',
          ],
          'limit': limit,
          'offset': offset,
          'order': 'name asc',
        },
      });
      return (OdooBinaryNormalizer.normalize(result) as List)
          .cast<Map<String, dynamic>>();
    } catch (_) {
      // Offline fallback: search and paginate from the local product cache.
      final cached = await DropdownCacheService.instance.getProducts();
      final term = searchQuery?.trim().toLowerCase() ?? '';
      final filtered = term.isEmpty
          ? cached
          : cached.where((p) {
              final name = p['name']?.toString().toLowerCase() ?? '';
              final code = p['default_code']?.toString().toLowerCase() ?? '';
              return name.contains(term) || code.contains(term);
            }).toList();
      final start = offset.clamp(0, filtered.length);
      final end = (offset + limit).clamp(0, filtered.length);
      return filtered.sublist(start, end);
    }
  }

  /// Get total count of products matching the search criteria.
  /// Falls back to the local cache when Odoo is unreachable.
  Future<int> getProductCount({
    String? searchQuery,
    bool storableOnly = true,
  }) async {
    try {
      final client = await OdooSessionManager.getClientEnsured();

      List<dynamic> domain = [];
      if (storableOnly) {
        domain.add('|');
        domain.add(['type', '=', 'product']);
        domain.add(['type', '=', 'consu']);
      }
      if (searchQuery != null && searchQuery.isNotEmpty) {
        domain.add('|');
        domain.add(['name', 'ilike', searchQuery]);
        domain.add('|');
        domain.add(['default_code', 'ilike', searchQuery]);
        domain.add(['barcode', 'ilike', searchQuery]);
      }

      final result = await client.callKw({
        'model': 'product.product',
        'method': 'search_count',
        'args': [domain],
        'kwargs': {},
      });
      return result as int;
    } catch (_) {
      // Offline fallback: count from cache
      final cached = await DropdownCacheService.instance.getProducts();
      final term = searchQuery?.trim().toLowerCase() ?? '';
      if (term.isEmpty) return cached.length;
      return cached
          .where((p) =>
              p['name']?.toString().toLowerCase().contains(term) == true ||
              p['default_code']?.toString().toLowerCase().contains(term) ==
                  true)
          .length;
    }
  }
}
