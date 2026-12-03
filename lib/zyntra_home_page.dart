import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/supabase_config.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_product_detail_page.dart';
import 'package:zyntra/zyntra_role_signup_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraHomePage extends StatefulWidget {
  const ZyntraHomePage({super.key, this.onOpenAccountTab, this.onOpenSignupTab});

  final VoidCallback? onOpenAccountTab;
  final VoidCallback? onOpenSignupTab;

  @override
  State<ZyntraHomePage> createState() => _ZyntraHomePageState();
}

class _ZyntraHomePageState extends State<ZyntraHomePage> {
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _wishlistIds = <int>{};
  final Set<int> _busyWishlistIds = <int>{};
  _HomeCatalogData? _catalogData;
  bool _loadingCatalog = true;
  String _catalogSessionKey = '';
  String _searchQuery = '';
  int _wishlistRevision = -1;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final nextKey = '${profile?.authUserId ?? 'guest'}:${profile?.role.id ?? 0}';
    final shouldReloadForSession = _catalogSessionKey != nextKey || (_catalogData == null && !_loadingCatalog);
    final shouldReloadForWishlist = _wishlistRevision != session.wishlistRevision;
    _wishlistRevision = session.wishlistRevision;
    if (!shouldReloadForSession && !shouldReloadForWishlist && (_catalogData != null || _loadingCatalog)) {
      return;
    }
    _catalogSessionKey = nextKey;
    unawaited(_loadCatalog(profile: profile));
  }

  Future<void> _loadCatalog({ZyntraSessionProfile? profile}) async {
    if (mounted) {
      setState(() {
        _loadingCatalog = true;
      });
    }

    final data = await _fetchCatalog(profile);
    if (!mounted) {
      return;
    }

    setState(() {
      _catalogData = data;
      _loadingCatalog = false;
      _wishlistIds
        ..clear()
        ..addAll(data.wishlistIds);
    });
  }

  Future<_HomeCatalogData> _fetchCatalog(ZyntraSessionProfile? profile) async {
    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> productRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> attachmentRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> categoryRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> reviewRows = const <Map<String, dynamic>>[];
    final wishlistIds = <int>{};

    try {
      final rows = await client
          .from('products')
          .select('product_id, user_id, category_id, product_name, price, qty, status, updated_at')
          .eq('status', 1)
          .order('updated_at', ascending: false)
          .limit(120);
      productRows = _mapRows(rows);
    } catch (_) {
      return const _HomeCatalogData(
        products: <_ProductItem>[],
        wishlistIds: <int>{},
        notice: 'Live products are unavailable right now. Please try again shortly.',
      );
    }

    final productIds = productRows.map((row) => _asInt(row['product_id'])).where((value) => value > 0).toList();
    final categoryIds = productRows.map((row) => _asInt(row['category_id'])).where((value) => value > 0).toSet().toList();
    if (productIds.isNotEmpty) {
      try {
        final rows = await client
            .from('product_attachments')
            .select('product_id, attachment, created_at')
            .eq('status', 1)
            .inFilter('product_id', productIds)
            .order('created_at', ascending: true);
        attachmentRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some product images are unavailable right now.';
      }

      try {
        final rows = await client
            .from('product_reviews')
            .select('product_id, rating')
            .inFilter('product_id', productIds);
        reviewRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Product reviews are unavailable right now.';
      }
    }

    if (categoryIds.isNotEmpty) {
      try {
        final rows = await client
            .from('categories')
            .select('category_id, category_name, status')
            .eq('status', 1)
            .inFilter('category_id', categoryIds)
            .order('category_name', ascending: true);
        categoryRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Product categories are unavailable right now.';
      }
    }

    final missingWebsiteUrlForLegacyImages = ZyntraSupabaseConfig.normalizedWebsiteUrl == null &&
        attachmentRows.any((row) => _isLegacyWebsiteAttachment(row['attachment']));
    if (missingWebsiteUrlForLegacyImages) {
      notice ??= 'Product images use legacy website paths. Run the app with WEBSITE_URL or migrate attachments to Supabase public URLs.';
    }

    if (profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0) {
      try {
        final rows = await client
            .from('wishlists')
            .select('product_id')
            .eq('user_id', profile!.userId);
        for (final row in _mapRows(rows)) {
          final productId = _asInt(row['product_id']);
          if (productId > 0) {
            wishlistIds.add(productId);
          }
        }
      } catch (_) {
        notice ??= 'Wishlist syncing is unavailable right now.';
      }
    }

    final attachmentCandidatesByProductId = <int, List<Object?>>{};
    for (final row in attachmentRows) {
      final productId = _asInt(row['product_id']);
      final attachment = row['attachment'];
      final rawAttachment = (attachment ?? '').toString().trim();
      if (productId <= 0 || rawAttachment.isEmpty) {
        continue;
      }
      attachmentCandidatesByProductId.putIfAbsent(productId, () => <Object?>[]).add(attachment);
    }

    final imageByProductId = <int, String>{};
    var unresolvedAttachmentCount = 0;
    for (final entry in attachmentCandidatesByProductId.entries) {
      final sortedCandidates = List<Object?>.from(entry.value)
        ..sort((left, right) => _attachmentPriority(right).compareTo(_attachmentPriority(left)));

      for (final attachment in sortedCandidates) {
        final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(attachment);
        if (imageUrl == null || imageUrl.isEmpty) {
          unresolvedAttachmentCount += 1;
          continue;
        }

        imageByProductId[entry.key] = imageUrl;
        break;
      }
    }

    if (attachmentRows.isNotEmpty && imageByProductId.isEmpty && unresolvedAttachmentCount > 0) {
      notice ??= 'Product images were found, but their attachment paths could not be resolved for the mobile card view.';
    }

    final categoryNameById = <int, String>{
      for (final row in categoryRows)
        if (((row['category_name'] ?? '').toString().trim().isNotEmpty))
          _asInt(row['category_id']): (row['category_name'] ?? '').toString().trim(),
    };
    final reviewSummaryByProductId = <int, ({int count, double average})>{};
    for (final row in reviewRows) {
      final productId = _asInt(row['product_id']);
      final rating = _asDouble(row['rating']);
      if (productId <= 0 || rating <= 0) {
        continue;
      }
      final current = reviewSummaryByProductId[productId];
      if (current == null) {
        reviewSummaryByProductId[productId] = (count: 1, average: rating);
        continue;
      }
      final nextCount = current.count + 1;
      final total = (current.average * current.count) + rating;
      reviewSummaryByProductId[productId] = (count: nextCount, average: total / nextCount);
    }

    final products = productRows
        .map(
          (row) {
            final status = _asInt(row['status']);
            final productId = _asInt(row['product_id']);
            final categoryId = _asInt(row['category_id']);
            final productName = (row['product_name'] ?? 'Unnamed product').toString().trim();
            final reviewSummary = reviewSummaryByProductId[productId];
            return _ProductItem(
              id: productId,
              name: productName.isEmpty ? 'Unnamed product' : productName,
              categoryId: categoryId,
              categoryName: categoryNameById[categoryId] ?? '',
              price: _formatPrice(_asDouble(row['price'])),
              imageUrl: imageByProductId[productId],
              icon: _iconForProductName(productName),
              color: _colorForProduct(productId),
              status: status,
              reviewCount: reviewSummary?.count ?? 0,
              averageRating: reviewSummary?.average ?? 0,
            );
          },
        )
        .where((product) => product.id > 0 && product.status == 1)
        .toList();

    return _HomeCatalogData(products: products, wishlistIds: wishlistIds, notice: notice);
  }

  Future<void> _toggleWishlist(_ProductItem product, ZyntraSessionProfile? profile) async {
    final isBuyer = profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0;
    if (profile == null) {
      widget.onOpenAccountTab?.call();
      return;
    }

    if (!isBuyer) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wishlist is available for buyer accounts only.')),
      );
      return;
    }

    if (_busyWishlistIds.contains(product.id)) {
      return;
    }

    final wasWishlisted = _wishlistIds.contains(product.id);
    setState(() {
      _busyWishlistIds.add(product.id);
      if (wasWishlisted) {
        _wishlistIds.remove(product.id);
      } else {
        _wishlistIds.add(product.id);
      }
    });

    try {
      final client = Supabase.instance.client;
      if (wasWishlisted) {
        await client.from('wishlists').delete().eq('user_id', profile.userId).eq('product_id', product.id);
      } else {
        await client.from('wishlists').insert({'user_id': profile.userId, 'product_id': product.id});
      }
      if (mounted) {
        ZyntraSessionScope.read(context).notifyWishlistChanged();
      }
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (wasWishlisted) {
          _wishlistIds.add(product.id);
        } else {
          _wishlistIds.remove(product.id);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your wishlist right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (wasWishlisted) {
          _wishlistIds.add(product.id);
        } else {
          _wishlistIds.remove(product.id);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update your wishlist right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyWishlistIds.remove(product.id);
        });
      }
    }
  }

  List<Map<String, dynamic>> _mapRows(dynamic rows) {
    if (rows is! List) {
      return const <Map<String, dynamic>>[];
    }
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  int _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  double _asDouble(Object? value) {
    if (value is double) {
      return value;
    }
    if (value is int) {
      return value.toDouble();
    }
    if (value is num) {
      return value.toDouble();
    }
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _formatPrice(double value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final whole = parts.first;
    final decimals = parts.length > 1 ? parts.last : '00';
    final buffer = StringBuffer();
    for (var index = 0; index < whole.length; index += 1) {
      final remaining = whole.length - index;
      buffer.write(whole[index]);
      if (remaining > 1 && remaining % 3 == 1) {
        buffer.write(',');
      }
    }
    return '₱${buffer.toString()}.$decimals';
  }

  IconData _iconForProductName(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('phone') || lower.contains('iphone') || lower.contains('smartphone')) {
      return Icons.smartphone_rounded;
    }
    if (lower.contains('laptop') || lower.contains('notebook') || lower.contains('macbook')) {
      return Icons.laptop_chromebook_rounded;
    }
    if (lower.contains('watch')) {
      return Icons.watch_rounded;
    }
    if (lower.contains('headphone') || lower.contains('earbud') || lower.contains('speaker')) {
      return Icons.headphones_rounded;
    }
    if (lower.contains('tablet') || lower.contains('ipad')) {
      return Icons.tablet_mac_rounded;
    }
    return Icons.devices_rounded;
  }

  Color _colorForProduct(int productId) {
    const palette = <Color>[
      Color(0xFF2563EB),
      Color(0xFF7C3AED),
      Color(0xFFDB2777),
      Color(0xFF059669),
      Color(0xFFD97706),
      Color(0xFF0EA5E9),
    ];
    if (productId <= 0) {
      return palette.first;
    }
    return palette[productId % palette.length];
  }

  bool _isLegacyWebsiteAttachment(Object? value) {
    final attachment = (value ?? '').toString().trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (attachment.isEmpty) {
      return false;
    }
    if (attachment.startsWith('zyntra-uploads/products/') ||
        attachment.startsWith('zyntra-uploads/product_images/') ||
        attachment.startsWith('storage/v1/object/public/zyntra-uploads/') ||
        attachment.startsWith('product_images/')) {
      return false;
    }
    return attachment.startsWith('uploads/') ||
        attachment.startsWith('images/') ||
        attachment.startsWith('static/') ||
        attachment.startsWith('products/');
  }

  int _attachmentPriority(Object? value) {
    final attachment = (value ?? '').toString().trim();
    if (attachment.isEmpty) {
      return 0;
    }
    if (attachment.startsWith('http://') || attachment.startsWith('https://')) {
      if (attachment.contains('/storage/v1/object/public/zyntra-uploads/')) {
        return 700;
      }
      return 650;
    }

    final cleanPath = attachment.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (cleanPath.startsWith('storage/v1/object/public/zyntra-uploads/')) {
      return 620;
    }
    if (cleanPath.startsWith('zyntra-uploads/product_images/')) {
      return 600;
    }
    if (cleanPath.startsWith('zyntra-uploads/products/')) {
      return 590;
    }
    if (cleanPath.startsWith('product_images/')) {
      return 580;
    }
    if (cleanPath.startsWith('products/')) {
      return 570;
    }
    if (RegExp(r'^\d+/\d+/.+').hasMatch(cleanPath)) {
      return 560;
    }
    if (cleanPath.startsWith('uploads/products/')) {
      return 520;
    }
    if (cleanPath.startsWith('uploads/') || cleanPath.startsWith('static/') || cleanPath.startsWith('images/')) {
      return 400;
    }
    return 300;
  }

  List<_ProductItem> _filterProducts(List<_ProductItem> products) {
    final normalizedQuery = _searchQuery.trim().toLowerCase();
    if (normalizedQuery.isEmpty) {
      return products;
    }

    return products.where((product) {
      final searchableText = '${product.name} ${product.categoryName} ${product.price}'.toLowerCase();
      return searchableText.contains(normalizedQuery);
    }).toList();
  }

  List<Widget> _buildFeaturedProductRows({
    required List<_ProductItem> products,
    required int productColumns,
    required ZyntraSessionProfile? profile,
  }) {
    final children = <Widget>[];

    for (var start = 0; start < products.length; start += productColumns) {
      final end = (start + productColumns).clamp(0, products.length);
      final rowProducts = products.sublist(start, end);

      children.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < productColumns; index++) ...[
              if (index < rowProducts.length)
                Expanded(
                  child: _ProductCard(
                    product: rowProducts[index],
                    isWishlisted: _wishlistIds.contains(rowProducts[index].id),
                    isWishlistBusy: _busyWishlistIds.contains(rowProducts[index].id),
                    onTap: () => _openProductDetail(rowProducts[index]),
                    onWishlistToggle: () => _toggleWishlist(rowProducts[index], profile),
                  ),
                )
              else
                const Expanded(child: SizedBox.shrink()),
              if (index < productColumns - 1) const SizedBox(width: 14),
            ],
          ],
        ),
      );

      final isLastRow = end >= products.length;
      if (!isLastRow) {
        children.add(const SizedBox(height: 14));
      }
    }

    return children;
  }

  Future<void> _openProductDetail(_ProductItem product) async {
    final didChangeWishlist = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ZyntraProductDetailPage(
          productId: product.id,
          productName: product.name,
          priceLabel: product.price,
          imageUrl: product.imageUrl,
          icon: product.icon,
          color: product.color,
          initiallyWishlisted: _wishlistIds.contains(product.id),
          onOpenAccountTab: widget.onOpenAccountTab,
          onOpenSignupTab: widget.onOpenSignupTab,
        ),
      ),
    );

    if (didChangeWishlist == true && mounted) {
      await _loadCatalog(profile: ZyntraSessionScope.read(context).profile);
    }
  }

  void _openSellerSignup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ZyntraRoleSignupPage.seller(),
      ),
    );
  }

  void _openDeliverySignup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ZyntraRoleSignupPage.delivery(),
      ),
    );
  }

  void _openAllProducts(List<_ProductItem> products, String? notice) {
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => _AllProductsPage(
          products: products,
          notice: notice,
          initialWishlistIds: _wishlistIds,
          profile: ZyntraSessionScope.read(context).profile,
          onProductTap: _openProductDetail,
          onWishlistChanged: () {
            if (mounted) {
              _loadCatalog(profile: ZyntraSessionScope.read(context).profile);
            }
          },
        ),
      ),
    ).then((didChange) {
      if (didChange == true && mounted) {
        _loadCatalog(profile: ZyntraSessionScope.read(context).profile);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final catalogData = _catalogData;
    final products = catalogData?.products ?? const <_ProductItem>[];
    final filteredProducts = _filterProducts(products);
    final displayedFeaturedProducts = _searchQuery.trim().isEmpty
        ? filteredProducts.take(12).toList()
        : filteredProducts;
    final welcomeName = profile?.firstName ?? profile?.fullName ?? 'there';
    final roleLabel = profile?.roleLabel;
    final canShowRoleSignup = profile == null || profile.role == ZyntraUserRole.buyer;

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final isCompact = width < 360;
            final isSmall = width < 600;
            final isMedium = width >= 600 && width < 900;
            final horizontalPadding = isCompact ? 16.0 : 20.0;
            final productColumns = width >= 980 ? 4 : width >= 680 ? 3 : 2;
            final featureCardWidth = width >= 900 ? 240.0 : width >= 600 ? 220.0 : width * 0.72;

            return RefreshIndicator(
              onRefresh: () => _loadCatalog(profile: profile),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontalPadding, 16, horizontalPadding, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Good day,',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: const Color(0xFF6B7280),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Welcome, $welcomeName',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (roleLabel != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Signed in as $roleLabel',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: const Color(0xFF2563EB),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x140F172A),
                                blurRadius: 16,
                                offset: Offset(0, 8),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.notifications_none_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x120F172A),
                            blurRadius: 18,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.search_rounded, color: Color(0xFF6B7280)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              onChanged: (value) {
                                setState(() {
                                  _searchQuery = value;
                                });
                              },
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Search smartphones, laptops, gadgets...',
                                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                                  color: const Color(0xFF9CA3AF),
                                ),
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                              ),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: const Color(0xFF111827),
                              ),
                            ),
                          ),
                          if (_searchQuery.trim().isNotEmpty)
                            IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchQuery = '';
                                });
                              },
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              icon: const Icon(Icons.close_rounded, color: Color(0xFF6B7280), size: 18),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    _SectionHeader(
                      title: 'Featured products',
                      subtitle: 'Fresh electronics picks streamed from your live catalog.',
                      actionLabel: 'See all',
                      onActionPressed: products.isEmpty ? null : () => _openAllProducts(products, catalogData?.notice),
                      isCompact: isCompact,
                    ),
                    if (catalogData?.notice case final notice?) ...[
                      const SizedBox(height: 12),
                      _InlineNoticeCard(message: notice),
                    ],
                    if (_searchQuery.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Showing ${filteredProducts.length} result${filteredProducts.length == 1 ? '' : 's'} for "${_searchQuery.trim()}"',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: const Color(0xFF64748B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (_loadingCatalog && catalogData == null)
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: productColumns * 2,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: productColumns,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 14,
                          mainAxisExtent: isSmall ? 272 : 288,
                        ),
                        itemBuilder: (context, index) => const _ProductCardSkeleton(),
                      )
                    else if (products.isEmpty)
                      const _EmptyCatalogCard()
                    else if (displayedFeaturedProducts.isEmpty)
                      _SearchEmptyCatalogCard(query: _searchQuery.trim())
                    else
                      Column(
                        children: _buildFeaturedProductRows(
                          products: displayedFeaturedProducts,
                          productColumns: productColumns,
                          profile: profile,
                        ),
                      ),
                    const SizedBox(height: 28),
                    _HeroSection(
                      theme: theme,
                      isSmall: isSmall,
                      isMedium: isMedium,
                      canShowRoleSignup: canShowRoleSignup,
                      roleLabel: roleLabel,
                      onOpenDeliverySignup: _openDeliverySignup,
                      onOpenSellerSignup: _openSellerSignup,
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: const [
                        _TrustBadge(icon: Icons.verified_user_rounded, label: 'Secure Payments'),
                        _TrustBadge(icon: Icons.local_shipping_rounded, label: 'Nationwide Delivery'),
                        _TrustBadge(icon: Icons.support_agent_rounded, label: '24/7 Support'),
                      ],
                    ),
                    const SizedBox(height: 28),
                    _SectionHeader(
                      title: 'Why shop with Zyntra',
                      subtitle: 'A mobile-friendly version of your storefront experience.',
                      isCompact: isCompact,
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: isSmall ? 196 : 184,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _featureItems.length,
                        separatorBuilder: (_, index) => const SizedBox(width: 14),
                        itemBuilder: (context, index) {
                          final feature = _featureItems[index];
                          return SizedBox(
                            width: featureCardWidth,
                            child: _FeatureCard(feature: feature),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 28),
                    _NewsletterCard(theme: theme),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HeroSection extends StatelessWidget {
  const _HeroSection({
    required this.theme,
    required this.isSmall,
    required this.isMedium,
    required this.canShowRoleSignup,
    required this.roleLabel,
    required this.onOpenDeliverySignup,
    required this.onOpenSellerSignup,
  });

  final ThemeData theme;
  final bool isSmall;
  final bool isMedium;
  final bool canShowRoleSignup;
  final String? roleLabel;
  final VoidCallback onOpenDeliverySignup;
  final VoidCallback onOpenSellerSignup;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1D4ED8), Color(0xFF4338CA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x331D4ED8),
            blurRadius: 26,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.stars_rounded, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Premium Electronics Marketplace',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Elevate Your Tech Experience with Zyntra',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            canShowRoleSignup
                ? 'Discover smartphones, laptops, and trusted gadgets with secure checkout and nationwide delivery.'
                : 'Your $roleLabel session is active across the app. Use the profile tab to review your account details and logout only when you are done.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: Colors.white.withValues(alpha: 0.88),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          if (canShowRoleSignup)
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: isSmall ? double.infinity : isMedium ? 200 : 220,
                  child: OutlinedButton.icon(
                    onPressed: onOpenDeliverySignup,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: const Text('Deliver'),
                  ),
                ),
                SizedBox(
                  width: isSmall ? double.infinity : isMedium ? 200 : 220,
                  child: OutlinedButton.icon(
                    onPressed: onOpenSellerSignup,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    icon: const Icon(Icons.storefront_outlined),
                    label: const Text('Sell'),
                  ),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.verified_user_rounded, color: Colors.white, size: 18),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      '$roleLabel session active',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: isSmall
                ? Column(
                    children: [
                      Container(
                        height: 150,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFE0EAFF), Color(0xFFC7D2FE)],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.devices_rounded,
                            size: 72,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Column(
                        children: [
                          _MiniInfoCard(
                            icon: Icons.phone_iphone_rounded,
                            title: 'Latest Models',
                            subtitle: '2024 Collection',
                            color: Color(0xFF2563EB),
                          ),
                          SizedBox(height: 10),
                          _MiniInfoCard(
                            icon: Icons.verified_rounded,
                            title: '1 Year',
                            subtitle: 'Warranty',
                            color: Color(0xFF059669),
                          ),
                          SizedBox(height: 10),
                          _MiniInfoCard(
                            icon: Icons.headset_mic_rounded,
                            title: '24/7',
                            subtitle: 'Support',
                            color: Color(0xFFD97706),
                          ),
                        ],
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 150,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFE0EAFF), Color(0xFFC7D2FE)],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Icon(
                            Icons.devices_rounded,
                            size: 72,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      const SizedBox(
                        width: 116,
                        child: Column(
                          children: [
                            _MiniInfoCard(
                              icon: Icons.phone_iphone_rounded,
                              title: 'Latest Models',
                              subtitle: '2024 Collection',
                              color: Color(0xFF2563EB),
                            ),
                            SizedBox(height: 10),
                            _MiniInfoCard(
                              icon: Icons.verified_rounded,
                              title: '1 Year',
                              subtitle: 'Warranty',
                              color: Color(0xFF059669),
                            ),
                            SizedBox(height: 10),
                            _MiniInfoCard(
                              icon: Icons.headset_mic_rounded,
                              title: '24/7',
                              subtitle: 'Support',
                              color: Color(0xFFD97706),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MiniInfoCard extends StatelessWidget {
  const _MiniInfoCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xFF6B7280),
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TrustBadge extends StatelessWidget {
  const _TrustBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: const Color(0xFF2563EB)),
          const SizedBox(width: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onActionPressed,
    this.isCompact = false,
  });

  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onActionPressed;
  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    return isCompact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF6B7280),
                      height: 1.45,
                    ),
              ),
              if (actionLabel != null) ...[
                const SizedBox(height: 10),
                InkWell(
                  onTap: onActionPressed,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      actionLabel!,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: onActionPressed == null ? const Color(0xFF94A3B8) : const Color(0xFF2563EB),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: const Color(0xFF6B7280),
                            height: 1.45,
                          ),
                    ),
                  ],
                ),
              ),
              if (actionLabel != null) ...[
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: InkWell(
                    onTap: onActionPressed,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Text(
                        actionLabel!,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: onActionPressed == null ? const Color(0xFF94A3B8) : const Color(0xFF2563EB),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.feature});

  final _FeatureItem feature;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x120F172A),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: feature.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(feature.icon, color: feature.color),
          ),
          const SizedBox(height: 18),
          Text(
            feature.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Text(
              feature.description,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF6B7280),
                    height: 1.45,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.isWishlisted,
    required this.isWishlistBusy,
    required this.onTap,
    required this.onWishlistToggle,
    this.showWishlistToggle = true,
  });

  final _ProductItem product;
  final bool isWishlisted;
  final bool isWishlistBusy;
  final VoidCallback onTap;
  final VoidCallback onWishlistToggle;
  final bool showWishlistToggle;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x100F172A),
                blurRadius: 16,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 174,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        product.color.withValues(alpha: 0.16),
                        product.color.withValues(alpha: 0.05),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(6, 26, 6, 4),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.82),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.7)),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x120F172A),
                                  blurRadius: 14,
                                  offset: Offset(0, 8),
                                ),
                              ],
                            ),
                            child: product.imageUrl == null
                                ? _ProductImageFallback(product: product)
                                : ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.network(
                                      product.imageUrl!,
                                      fit: BoxFit.contain,
                                      filterQuality: FilterQuality.high,
                                      errorBuilder: (context, error, stackTrace) => _ProductImageFallback(product: product),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      if (showWishlistToggle)
                        Align(
                          alignment: Alignment.topRight,
                          child: InkWell(
                            onTap: isWishlistBusy ? null : onWishlistToggle,
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.96),
                                shape: BoxShape.circle,
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x120F172A),
                                    blurRadius: 10,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: isWishlistBusy
                                  ? const Padding(
                                      padding: EdgeInsets.all(9),
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : Icon(
                                      isWishlisted ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                      color: isWishlisted ? const Color(0xFFDC2626) : const Color(0xFF111827),
                                      size: 18,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _truncateProductName(product.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            height: 1.3,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      product.price,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: const Color(0xFF1D4ED8),
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewsletterCard extends StatelessWidget {
  const _NewsletterCard({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xFF1D4ED8),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Stay Updated',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Get first access to new gadgets, exclusive deals, and launch promos right from the app.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: Colors.white.withValues(alpha: 0.88),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {},
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1D4ED8),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: const Icon(Icons.mail_outline_rounded),
              label: const Text('Subscribe for updates'),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureItem {
  const _FeatureItem({
    required this.icon,
    required this.title,
    required this.description,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String description;
  final Color color;
}

class _ProductItem {
  const _ProductItem({
    required this.id,
    required this.name,
    required this.categoryId,
    required this.categoryName,
    required this.price,
    required this.imageUrl,
    required this.icon,
    required this.color,
    required this.status,
    required this.reviewCount,
    required this.averageRating,
  });

  final int id;
  final String name;
  final int categoryId;
  final String categoryName;
  final String price;
  final String? imageUrl;
  final IconData icon;
  final Color color;
  final int status;
  final int reviewCount;
  final double averageRating;
}

class _HomeCatalogData {
  const _HomeCatalogData({
    required this.products,
    required this.wishlistIds,
    required this.notice,
  });

  final List<_ProductItem> products;
  final Set<int> wishlistIds;
  final String? notice;
}

class _InlineNoticeCard extends StatelessWidget {
  const _InlineNoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF1E3A8A),
                    height: 1.45,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AllProductsPage extends StatefulWidget {
  const _AllProductsPage({
    required this.products,
    required this.notice,
    required this.initialWishlistIds,
    required this.profile,
    required this.onProductTap,
    required this.onWishlistChanged,
  });

  final List<_ProductItem> products;
  final String? notice;
  final Set<int> initialWishlistIds;
  final ZyntraSessionProfile? profile;
  final Future<void> Function(_ProductItem product) onProductTap;
  final VoidCallback onWishlistChanged;

  @override
  State<_AllProductsPage> createState() => _AllProductsPageState();
}

class _AllProductsPageState extends State<_AllProductsPage> {
  final TextEditingController _searchController = TextEditingController();
  late final Set<int> _wishlistIds = Set<int>.from(widget.initialWishlistIds);
  final Set<int> _busyWishlistIds = <int>{};
  String _searchQuery = '';
  int? _selectedCategoryId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_ProductItem> _filterProducts() {
    final normalizedQuery = _searchQuery.trim().toLowerCase();
    return widget.products.where((product) {
      final matchesCategory = _selectedCategoryId == null || product.categoryId == _selectedCategoryId;
      if (!matchesCategory) {
        return false;
      }
      if (normalizedQuery.isEmpty) {
        return true;
      }
      final searchableText = '${product.name} ${product.categoryName} ${product.price}'.toLowerCase();
      return searchableText.contains(normalizedQuery);
    }).toList();
  }

  Future<void> _toggleWishlist(_ProductItem product) async {
    final profile = widget.profile;
    final isBuyer = profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0;
    if (profile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in with a buyer account to use the wishlist.')),
      );
      return;
    }

    if (!isBuyer) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wishlist is available for buyer accounts only.')),
      );
      return;
    }

    if (_busyWishlistIds.contains(product.id)) {
      return;
    }

    final wasWishlisted = _wishlistIds.contains(product.id);
    setState(() {
      _busyWishlistIds.add(product.id);
      if (wasWishlisted) {
        _wishlistIds.remove(product.id);
      } else {
        _wishlistIds.add(product.id);
      }
    });

    try {
      final client = Supabase.instance.client;
      if (wasWishlisted) {
        await client.from('wishlists').delete().eq('user_id', profile.userId).eq('product_id', product.id);
      } else {
        await client.from('wishlists').insert({'user_id': profile.userId, 'product_id': product.id});
      }
      if (mounted) {
        ZyntraSessionScope.read(context).notifyWishlistChanged();
        widget.onWishlistChanged();
      }
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (wasWishlisted) {
          _wishlistIds.add(product.id);
        } else {
          _wishlistIds.remove(product.id);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your wishlist right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (wasWishlisted) {
          _wishlistIds.add(product.id);
        } else {
          _wishlistIds.remove(product.id);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update your wishlist right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyWishlistIds.remove(product.id);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredProducts = _filterProducts();
    final categories = widget.products
        .where((product) => product.categoryId > 0 && product.categoryName.trim().isNotEmpty)
        .fold<Map<int, String>>(<int, String>{}, (map, product) {
          map[product.categoryId] = product.categoryName;
          return map;
        })
        .entries
        .toList()
      ..sort((left, right) => left.value.toLowerCase().compareTo(right.value.toLowerCase()));

    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(title: const Text('All Featured Products')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final isCompact = width < 360;
            final isSmall = width < 600;
            final productColumns = width >= 980 ? 4 : width >= 680 ? 3 : 2;
            final horizontalPadding = isCompact ? 16.0 : 20.0;

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SectionHeader(
                    title: 'Featured products',
                    subtitle: 'Browse every featured item currently available in the catalog.',
                    isCompact: isCompact,
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x120F172A),
                          blurRadius: 18,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.search_rounded, color: Color(0xFF6B7280)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) {
                              setState(() {
                                _searchQuery = value;
                              });
                            },
                            textInputAction: TextInputAction.search,
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'Search featured products',
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        if (_searchQuery.trim().isNotEmpty)
                          IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            icon: const Icon(Icons.close_rounded, color: Color(0xFF6B7280), size: 18),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: ChoiceChip(
                            label: const Text('All'),
                            selected: _selectedCategoryId == null,
                            onSelected: (_) {
                              setState(() {
                                _selectedCategoryId = null;
                              });
                            },
                          ),
                        ),
                        for (final category in categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: ChoiceChip(
                              label: Text(category.value),
                              selected: _selectedCategoryId == category.key,
                              onSelected: (_) {
                                setState(() {
                                  _selectedCategoryId = category.key;
                                });
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.notice case final message?) ...[
                    const SizedBox(height: 12),
                    _InlineNoticeCard(message: message),
                  ],
                  const SizedBox(height: 16),
                  if (_searchQuery.trim().isNotEmpty || _selectedCategoryId != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Showing ${filteredProducts.length} result${filteredProducts.length == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: const Color(0xFF64748B),
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  if (widget.products.isEmpty)
                    const _EmptyCatalogCard()
                  else if (filteredProducts.isEmpty)
                    _SearchEmptyCatalogCard(query: _searchQuery.trim().isEmpty ? 'the selected category' : _searchQuery.trim())
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filteredProducts.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: productColumns,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 14,
                        mainAxisExtent: isSmall ? 300 : 312,
                      ),
                      itemBuilder: (context, index) {
                        final product = filteredProducts[index];
                        return _ProductCard(
                          product: product,
                          isWishlisted: _wishlistIds.contains(product.id),
                          isWishlistBusy: _busyWishlistIds.contains(product.id),
                          showWishlistToggle: true,
                          onTap: () async {
                            await widget.onProductTap(product);
                            if (!mounted) {
                              return;
                            }
                          },
                          onWishlistToggle: () => _toggleWishlist(product),
                        );
                      },
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _EmptyCatalogCard extends StatelessWidget {
  const _EmptyCatalogCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x100F172A),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xFFE0E7FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF4338CA), size: 28),
          ),
          const SizedBox(height: 14),
          Text(
            'No products available yet',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            'Active listings will appear here once sellers publish products to the catalog.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF6B7280),
                  height: 1.45,
                ),
          ),
        ],
      ),
    );
  }
}

class _SearchEmptyCatalogCard extends StatelessWidget {
  const _SearchEmptyCatalogCard({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x100F172A),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Icon(Icons.search_off_rounded, size: 34, color: Color(0xFF2563EB)),
          ),
          const SizedBox(height: 18),
          Text(
            'No products found',
            style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            'We could not find any featured products matching "$query". Try another product name or a shorter keyword.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF6B7280),
                  height: 1.5,
                ),
          ),
        ],
      ),
    );
  }
}

class _ProductCardSkeleton extends StatelessWidget {
  const _ProductCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x100F172A),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFE5E7EB),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 16,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE5E7EB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 16,
                  width: 88,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductImageFallback extends StatelessWidget {
  const _ProductImageFallback({required this.product});

  final _ProductItem product;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: product.color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Icon(product.icon, size: 40, color: product.color),
      ),
    );
  }
}

String _truncateProductName(String value, {int maxLength = 40}) {
  final trimmed = value.trim();
  if (trimmed.length <= maxLength) {
    return trimmed;
  }
  return '${trimmed.substring(0, maxLength)}...';
}

const List<_FeatureItem> _featureItems = [
  _FeatureItem(
    icon: Icons.local_shipping_rounded,
    title: 'Fast Delivery',
    description: 'Get electronics delivered quickly across the Philippines.',
    color: Color(0xFF2563EB),
  ),
  _FeatureItem(
    icon: Icons.shield_rounded,
    title: 'Secure Payment',
    description: 'Protected checkout flows designed for safer purchases.',
    color: Color(0xFF059669),
  ),
  _FeatureItem(
    icon: Icons.workspace_premium_rounded,
    title: 'Premium Quality',
    description: 'Shop from verified sellers and authentic product listings.',
    color: Color(0xFFD97706),
  ),
  _FeatureItem(
    icon: Icons.support_agent_rounded,
    title: '24/7 Support',
    description: 'Reach support anytime you need help with your orders.',
    color: Color(0xFF0EA5E9),
  ),
];
