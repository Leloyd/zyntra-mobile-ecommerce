import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_public_store_page.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraProductDetailPage extends StatefulWidget {
  const ZyntraProductDetailPage({
    super.key,
    required this.productId,
    required this.productName,
    required this.priceLabel,
    required this.imageUrl,
    required this.icon,
    required this.color,
    required this.initiallyWishlisted,
    this.onOpenAccountTab,
    this.onOpenSignupTab,
  });

  final int productId;
  final String productName;
  final String priceLabel;
  final String? imageUrl;
  final IconData icon;
  final Color color;
  final bool initiallyWishlisted;
  final VoidCallback? onOpenAccountTab;
  final VoidCallback? onOpenSignupTab;

  @override
  State<ZyntraProductDetailPage> createState() => _ZyntraProductDetailPageState();
}

class _ZyntraProductDetailPageState extends State<ZyntraProductDetailPage> {
  _ProductDetailData? _detail;
  List<_RelatedProductItem> _otherProducts = const <_RelatedProductItem>[];
  bool _loading = true;
  bool _loadingOtherProducts = true;
  bool _addingToCart = false;
  bool _wishlistBusy = false;
  bool _isWishlisted = false;
  bool _didChangeWishlist = false;
  String? _selectedVariantValue;
  String _sessionKey = '';
  int _wishlistRevision = -1;

  @override
  void initState() {
    super.initState();
    _isWishlisted = widget.initiallyWishlisted;
    _loadDetail();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final nextKey = '${profile?.authUserId ?? 'guest'}:${profile?.role.id ?? 0}';
    final shouldReloadForSession = _sessionKey != nextKey;
    final shouldReloadForWishlist = _wishlistRevision != session.wishlistRevision;
    _sessionKey = nextKey;
    _wishlistRevision = session.wishlistRevision;
    if ((shouldReloadForSession || shouldReloadForWishlist) && !_loading) {
      unawaited(_refreshWishlistState(profile));
    }
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _loadingOtherProducts = true;
    });

    final detailFuture = _fetchProductDetail();
    final otherProductsFuture = _fetchOtherProducts();
    final detail = await detailFuture;
    final otherProducts = await otherProductsFuture;
    if (!mounted) {
      return;
    }

    setState(() {
      _detail = detail;
      _otherProducts = otherProducts;
      _loading = false;
      _loadingOtherProducts = false;
      _selectedVariantValue = detail != null && detail.variantValues.length == 1 ? detail.variantValues.first : null;
    });

    final session = ZyntraSessionScope.read(context);
    await _refreshWishlistState(session.profile);
  }

  Future<void> _refreshWishlistState(ZyntraSessionProfile? profile) async {
    final isBuyer = profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0;
    if (!isBuyer) {
      if (mounted && _isWishlisted) {
        setState(() {
          _isWishlisted = false;
        });
      }
      return;
    }

    try {
      final rows = await Supabase.instance.client
          .from('wishlists')
          .select('wishlist_id')
          .eq('user_id', profile!.userId)
          .eq('product_id', widget.productId)
          .limit(1);
      final isWishlisted = _mapRows(rows).isNotEmpty;
      if (!mounted || _isWishlisted == isWishlisted) {
        return;
      }
      setState(() {
        _isWishlisted = isWishlisted;
      });
    } catch (_) {}
  }

  Future<List<_RelatedProductItem>> _fetchOtherProducts() async {
    final client = Supabase.instance.client;

    try {
      final productRows = _mapRows(
        await client
            .from('products')
            .select('product_id, product_name, price, status, updated_at')
            .eq('status', 1)
            .neq('product_id', widget.productId)
            .order('updated_at', ascending: false)
            .limit(6),
      );
      if (productRows.isEmpty) {
        return const <_RelatedProductItem>[];
      }

      final productIds = productRows.map((row) => _asInt(row['product_id'])).where((value) => value > 0).toList();
      List<Map<String, dynamic>> attachmentRows = const <Map<String, dynamic>>[];

      if (productIds.isNotEmpty) {
        try {
          attachmentRows = _mapRows(
            await client
                .from('product_attachments')
                .select('product_id, attachment, created_at')
                .eq('status', 1)
                .inFilter('product_id', productIds)
                .order('created_at', ascending: true),
          );
        } catch (_) {}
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
      for (final entry in attachmentCandidatesByProductId.entries) {
        final sortedCandidates = List<Object?>.from(entry.value)
          ..sort((left, right) => _attachmentPriority(right).compareTo(_attachmentPriority(left)));

        for (final attachment in sortedCandidates) {
          final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(attachment);
          if (imageUrl == null || imageUrl.isEmpty) {
            continue;
          }
          imageByProductId[entry.key] = imageUrl;
          break;
        }
      }

      return productRows
          .map(
            (row) {
              final productId = _asInt(row['product_id']);
              final name = (row['product_name'] ?? 'Unnamed product').toString().trim();
              return _RelatedProductItem(
                id: productId,
                name: name.isEmpty ? 'Unnamed product' : name,
                priceLabel: _formatPrice(_asDouble(row['price'])),
                imageUrl: imageByProductId[productId],
                icon: _iconForProductName(name),
                color: _colorForProduct(productId),
              );
            },
          )
          .where((product) => product.id > 0)
          .toList();
    } catch (_) {
      return const <_RelatedProductItem>[];
    }
  }

  Future<_ProductDetailData?> _fetchProductDetail() async {
    final client = Supabase.instance.client;

    try {
      final productRows = _mapRows(
        await client
            .from('products')
            .select('product_id, user_id, product_name, description, price, qty, status, variant_type, variant_values')
            .eq('product_id', widget.productId)
            .eq('status', 1)
            .limit(1),
      );
      if (productRows.isEmpty) {
        return null;
      }

      final productRow = productRows.first;
      String sellerStoreName = 'Verified Seller';
      try {
        final storePayload = await client.rpc(
          'get_public_store_summary',
          params: {'p_seller_id': _asInt(productRow['user_id'])},
        );
        if (storePayload is Map) {
          final storeMap = Map<String, dynamic>.from(storePayload);
          final resolvedStoreName = (storeMap['store_name'] ?? '').toString().trim();
          if (resolvedStoreName.isNotEmpty) {
            sellerStoreName = resolvedStoreName;
          }
        }
      } catch (_) {}

      final attachmentRows = _mapRows(
        await client
            .from('product_attachments')
            .select('product_id, attachment, created_at')
            .eq('product_id', widget.productId)
            .eq('status', 1)
            .order('created_at', ascending: true),
      );

      List<Map<String, dynamic>> reviewRows = const <Map<String, dynamic>>[];
      try {
        reviewRows = _mapRows(
          await client.rpc(
            'get_public_product_reviews',
            params: {'p_product_id': widget.productId},
          ),
        );
      } catch (_) {
        try {
          reviewRows = _mapRows(
            await client
                .from('product_reviews')
                .select('review_id, rating, comment, created_at')
                .eq('product_id', widget.productId)
                .order('created_at', ascending: false),
          );
        } catch (_) {}
      }

      final imageCandidates = attachmentRows.map((row) => row['attachment']).where((value) => value != null).toList();
      final sortedCandidates = List<Object?>.from(imageCandidates)
        ..sort((left, right) => _attachmentPriority(right).compareTo(_attachmentPriority(left)));
      final imageUrls = <String>[];
      final seenUrls = <String>{};

      if ((widget.imageUrl ?? '').trim().isNotEmpty) {
        imageUrls.add(widget.imageUrl!);
        seenUrls.add(widget.imageUrl!);
      }

      for (final attachment in sortedCandidates) {
        final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(attachment);
        if (imageUrl == null || imageUrl.isEmpty || seenUrls.contains(imageUrl)) {
          continue;
        }
        imageUrls.add(imageUrl);
        seenUrls.add(imageUrl);
      }

      final variantType = _normalizeVariantType((productRow['variant_type'] ?? 'none').toString());
      final variantValues = (productRow['variant_values'] ?? '')
          .toString()
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList();

      final reviews = reviewRows
          .map(
            (row) => _ProductReview(
              id: _asInt(row['review_id']),
              reviewerName: ((row['reviewer_name'] ?? '').toString().trim().isEmpty
                  ? 'Buyer'
                  : (row['reviewer_name'] ?? '').toString().trim()),
              rating: _asInt(row['rating']).clamp(0, 5),
              comment: (row['comment'] ?? '').toString().trim(),
              createdAt: DateTime.tryParse((row['created_at'] ?? '').toString()),
            ),
          )
          .toList();

      final reviewCount = reviews.length;
      final averageRating = reviewCount == 0
          ? 0.0
          : reviews.fold<double>(0, (sum, review) => sum + review.rating) / reviewCount;

      return _ProductDetailData(
        id: widget.productId,
        sellerId: _asInt(productRow['user_id']),
        sellerStoreName: sellerStoreName,
        name: (productRow['product_name'] ?? widget.productName).toString(),
        priceLabel: widget.priceLabel,
        imageUrls: imageUrls,
        icon: widget.icon,
        color: widget.color,
        description: (productRow['description'] ?? '').toString(),
        stock: _asInt(productRow['qty']),
        variantType: variantType,
        variantValues: variantValues,
        reviews: reviews,
        reviewCount: reviewCount,
        averageRating: averageRating,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _toggleWishlist() async {
    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    final isBuyer = profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0;

    if (profile == null) {
      _popAndOpenAccount(signup: false);
      return;
    }

    if (!isBuyer) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wishlist is available for buyer accounts only.')),
      );
      return;
    }

    if (_wishlistBusy) {
      return;
    }

    final wasWishlisted = _isWishlisted;
    setState(() {
      _wishlistBusy = true;
      _isWishlisted = !wasWishlisted;
    });

    try {
      final client = Supabase.instance.client;
      if (wasWishlisted) {
        await client.from('wishlists').delete().eq('user_id', profile.userId).eq('product_id', widget.productId);
      } else {
        await client.from('wishlists').insert({'user_id': profile.userId, 'product_id': widget.productId});
      }
      _didChangeWishlist = true;
      if (mounted) {
        ZyntraSessionScope.read(context).notifyWishlistChanged();
      }
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isWishlisted = wasWishlisted;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your wishlist right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isWishlisted = wasWishlisted;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update your wishlist right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _wishlistBusy = false;
        });
      }
    }
  }

  Future<void> _addToCart() async {
    final detail = _detail;
    if (detail == null) {
      return;
    }

    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    final isBuyer = profile?.role == ZyntraUserRole.buyer && (profile?.userId ?? 0) > 0;

    if (profile == null) {
      _popAndOpenAccount(signup: true);
      return;
    }

    if (!isBuyer) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cart is available for buyer accounts only.')),
      );
      return;
    }

    if (detail.stock <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This product is currently out of stock.')),
      );
      return;
    }

    if (detail.variantType != 'none' && (_selectedVariantValue ?? '').trim().isEmpty) {
      final label = detail.variantType == 'colors' ? 'color' : 'size';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please select a $label before adding to cart.')),
      );
      return;
    }

    setState(() {
      _addingToCart = true;
    });

    try {
      final client = Supabase.instance.client;
      final selectedVariantValue = (_selectedVariantValue ?? '').trim();
      final selectedVariantType = detail.variantType == 'none' ? 'none' : detail.variantType;
      final rows = _mapRows(
        await client
            .from('order_items')
            .select('order_items_id, quantity, reference, variant_type, variant_value')
            .eq('user_id', profile.userId)
            .eq('product_id', detail.id)
            .eq('status', 1),
      );

      final existing = rows.where((row) {
        final reference = (row['reference'] ?? '').toString().trim();
        if (reference.isNotEmpty) {
          return false;
        }
        final variantType = _normalizeVariantType((row['variant_type'] ?? 'none').toString());
        final variantValue = (row['variant_value'] ?? '').toString().trim();
        return variantType == selectedVariantType && variantValue == selectedVariantValue;
      }).toList();

      if (existing.isNotEmpty) {
        final entry = existing.first;
        await client
            .from('order_items')
            .update({'quantity': _asInt(entry['quantity']) + 1})
            .eq('order_items_id', _asInt(entry['order_items_id']))
            .eq('user_id', profile.userId);
      } else {
        await client.from('order_items').insert({
          'product_id': detail.id,
          'user_id': profile.userId,
          'quantity': 1,
          'reference': '',
          'status': 1,
          'variant_type': selectedVariantType,
          'variant_value': selectedVariantValue.isEmpty ? null : selectedVariantValue,
        });
      }

      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Product added to cart.')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to add this product to your cart right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to add this product to your cart right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _addingToCart = false;
        });
      }
    }
  }

  void _popAndOpenAccount({required bool signup}) {
    Navigator.of(context).pop(_didChangeWishlist);
    if (signup) {
      widget.onOpenSignupTab?.call();
    } else {
      widget.onOpenAccountTab?.call();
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
    if (lower.contains('camera')) {
      return Icons.photo_camera_rounded;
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

  String _normalizeVariantType(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'sizes' || normalized == 'colors') {
      return normalized;
    }
    return 'none';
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

  String _stripHtml(String value) {
    return value.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _formatReviewDate(DateTime? value) {
    if (value == null) {
      return 'Recently';
    }
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '${value.year}-$month-$day';
  }

  Future<void> _openOtherProduct(_RelatedProductItem product) async {
    final didChangeWishlist = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ZyntraProductDetailPage(
          productId: product.id,
          productName: product.name,
          priceLabel: product.priceLabel,
          imageUrl: product.imageUrl,
          icon: product.icon,
          color: product.color,
          initiallyWishlisted: _isWishlisted && product.id == widget.productId,
          onOpenAccountTab: widget.onOpenAccountTab,
          onOpenSignupTab: widget.onOpenSignupTab,
        ),
      ),
    );

    if (didChangeWishlist == true && mounted) {
      _didChangeWishlist = true;
    }
  }

  Future<void> _openSellerStore() async {
    final detail = _detail;
    if (detail == null || detail.sellerId <= 0) {
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ZyntraPublicStorePage(
          sellerId: detail.sellerId,
          initialStoreName: detail.sellerStoreName,
          onOpenAccountTab: widget.onOpenAccountTab,
          onOpenSignupTab: widget.onOpenSignupTab,
          onOpenProduct: (product) async {
            await Navigator.of(context).push<bool>(
              MaterialPageRoute<bool>(
                builder: (_) => ZyntraProductDetailPage(
                  productId: product.id,
                  productName: product.name,
                  priceLabel: product.priceLabel,
                  imageUrl: product.imageUrl,
                  icon: product.icon,
                  color: product.color,
                  initiallyWishlisted: false,
                  onOpenAccountTab: widget.onOpenAccountTab,
                  onOpenSignupTab: widget.onOpenSignupTab,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;

    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }
        Navigator.of(context).pop(_didChangeWishlist);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF6F8FC),
        appBar: AppBar(
          backgroundColor: const Color(0xFFF6F8FC),
          foregroundColor: const Color(0xFF0F172A),
          elevation: 0,
          scrolledUnderElevation: 0,
          title: const Text('Product Details'),
          leading: IconButton(
            onPressed: () => Navigator.of(context).pop(_didChangeWishlist),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
        ),
        body: RefreshIndicator(
          onRefresh: _loadDetail,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_loading)
                  const _ProductDetailSkeleton()
                else if (detail == null)
                  const _ProductDetailUnavailableCard()
                else
                  _ProductDetailContent(
                    detail: detail,
                    isWishlisted: _isWishlisted,
                    isWishlistBusy: _wishlistBusy,
                    selectedVariantValue: _selectedVariantValue,
                    isAddingToCart: _addingToCart,
                    onSelectVariant: (value) {
                      setState(() {
                        _selectedVariantValue = value;
                      });
                    },
                    onAddToCart: _addToCart,
                    onWishlistToggle: _toggleWishlist,
                    onOpenSellerStore: _openSellerStore,
                    stripHtml: _stripHtml,
                    formatReviewDate: _formatReviewDate,
                  ),
                const SizedBox(height: 24),
                _OtherProductsSection(
                  products: _otherProducts,
                  loading: _loadingOtherProducts,
                  onOpenProduct: _openOtherProduct,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OtherProductsSection extends StatelessWidget {
  const _OtherProductsSection({
    required this.products,
    required this.loading,
    required this.onOpenProduct,
  });

  final List<_RelatedProductItem> products;
  final bool loading;
  final ValueChanged<_RelatedProductItem> onOpenProduct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 360;
        final cardHeight = isCompact ? 252.0 : 242.0;
        final imageHeight = isCompact ? 136.0 : 146.0;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Other products',
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Discover more electronics you can view next.',
              style: theme.textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFF64748B),
                    height: 1.45,
                  ),
            ),
            const SizedBox(height: 14),
            if (loading)
              _OtherProductsSkeletonRow(cardHeight: cardHeight, imageHeight: imageHeight)
            else if (products.isEmpty)
              const _OtherProductsEmptyCard()
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: products.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  mainAxisExtent: cardHeight,
                ),
                itemBuilder: (context, index) => _OtherProductCard(
                  product: products[index],
                  imageHeight: imageHeight,
                  onTap: () => onOpenProduct(products[index]),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _OtherProductCard extends StatelessWidget {
  const _OtherProductCard({required this.product, required this.imageHeight, required this.onTap});

  final _RelatedProductItem product;
  final double imageHeight;
  final VoidCallback onTap;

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
              Container(
                height: imageHeight,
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
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: product.imageUrl == null
                      ? _ProductImageFallback(icon: product.icon, color: product.color)
                      : Image.network(
                          product.imageUrl!,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              _ProductImageFallback(icon: product.icon, color: product.color),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            height: 1.3,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      product.priceLabel,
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

class _OtherProductsSkeletonRow extends StatelessWidget {
  const _OtherProductsSkeletonRow({required this.cardHeight, required this.imageHeight});

  final double cardHeight;
  final double imageHeight;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 4,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        mainAxisExtent: cardHeight,
      ),
      itemBuilder: (context, index) => Container(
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
            Container(
              height: imageHeight,
              decoration: const BoxDecoration(
                color: Color(0xFFE5E7EB),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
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
                    width: 90,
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
      ),
    );
  }
}

class _OtherProductsEmptyCard extends StatelessWidget {
  const _OtherProductsEmptyCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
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
      child: Text(
        'More products will appear here as soon as sellers add fresh listings to the catalog.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: const Color(0xFF64748B),
              height: 1.45,
            ),
      ),
    );
  }
}

class _ProductDetailData {
  const _ProductDetailData({
    required this.id,
    required this.sellerId,
    required this.sellerStoreName,
    required this.name,
    required this.priceLabel,
    required this.imageUrls,
    required this.icon,
    required this.color,
    required this.description,
    required this.stock,
    required this.variantType,
    required this.variantValues,
    required this.reviews,
    required this.reviewCount,
    required this.averageRating,
  });

  final int id;
  final int sellerId;
  final String sellerStoreName;
  final String name;
  final String priceLabel;
  final List<String> imageUrls;
  final IconData icon;
  final Color color;
  final String description;
  final int stock;
  final String variantType;
  final List<String> variantValues;
  final List<_ProductReview> reviews;
  final int reviewCount;
  final double averageRating;
}

class _ProductReview {
  const _ProductReview({
    required this.id,
    required this.reviewerName,
    required this.rating,
    required this.comment,
    required this.createdAt,
  });

  final int id;
  final String reviewerName;
  final int rating;
  final String comment;
  final DateTime? createdAt;
}

class _RelatedProductItem {
  const _RelatedProductItem({
    required this.id,
    required this.name,
    required this.priceLabel,
    required this.imageUrl,
    required this.icon,
    required this.color,
  });

  final int id;
  final String name;
  final String priceLabel;
  final String? imageUrl;
  final IconData icon;
  final Color color;
}

class _ProductDetailContent extends StatefulWidget {
  const _ProductDetailContent({
    required this.detail,
    required this.isWishlisted,
    required this.isWishlistBusy,
    required this.selectedVariantValue,
    required this.isAddingToCart,
    required this.onSelectVariant,
    required this.onAddToCart,
    required this.onWishlistToggle,
    required this.onOpenSellerStore,
    required this.stripHtml,
    required this.formatReviewDate,
  });

  final _ProductDetailData detail;
  final bool isWishlisted;
  final bool isWishlistBusy;
  final String? selectedVariantValue;
  final bool isAddingToCart;
  final ValueChanged<String> onSelectVariant;
  final VoidCallback onAddToCart;
  final VoidCallback onWishlistToggle;
  final VoidCallback onOpenSellerStore;
  final String Function(String value) stripHtml;
  final String Function(DateTime? value) formatReviewDate;

  @override
  State<_ProductDetailContent> createState() => _ProductDetailContentState();
}

class _ProductDetailContentState extends State<_ProductDetailContent> {
  int _selectedImageIndex = 0;

  @override
  void didUpdateWidget(covariant _ProductDetailContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detail.id != widget.detail.id) {
      _selectedImageIndex = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final images = widget.detail.imageUrls;
    final currentImageUrl = images.isEmpty ? null : images[_selectedImageIndex.clamp(0, images.length - 1)];
    final plainDescription = widget.stripHtml(widget.detail.description);
    final descriptionText = plainDescription.isEmpty ? 'No description provided for this product yet.' : plainDescription;
    final hasVariants = widget.detail.variantType != 'none' && widget.detail.variantValues.isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x120F172A),
            blurRadius: 18,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.detail.name,
            style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
          ),
          const SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 1.1,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    widget.detail.color.withValues(alpha: 0.15),
                    widget.detail.color.withValues(alpha: 0.04),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(26),
              ),
              padding: const EdgeInsets.all(18),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(22),
                ),
                padding: const EdgeInsets.all(18),
                child: currentImageUrl == null
                    ? _ProductImageFallback(icon: widget.detail.icon, color: widget.detail.color)
                    : Image.network(
                        currentImageUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            _ProductImageFallback(icon: widget.detail.icon, color: widget.detail.color),
                      ),
              ),
            ),
          ),
          if (images.length > 1) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 76,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: images.length,
                separatorBuilder: (_, index) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final isSelected = index == _selectedImageIndex;
                  return InkWell(
                    onTap: () {
                      setState(() {
                        _selectedImageIndex = index;
                      });
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      width: 76,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                          width: isSelected ? 1.5 : 1,
                        ),
                      ),
                      child: Image.network(
                        images[index],
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            _ProductImageFallback(icon: widget.detail.icon, color: widget.detail.color),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 20),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Text(
                'Sold by:',
                style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
              ),
              InkWell(
                onTap: widget.onOpenSellerStore,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                  child: Text(
                    widget.detail.sellerStoreName,
                    style: theme.textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFF2563EB),
                          fontWeight: FontWeight.w800,
                          decoration: TextDecoration.underline,
                          decorationColor: const Color(0xFF2563EB),
                        ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  widget.detail.priceLabel,
                  style: theme.textTheme.headlineSmall?.copyWith(
                        color: const Color(0xFF1D4ED8),
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: widget.isWishlistBusy ? null : widget.onWishlistToggle,
                icon: Icon(
                  widget.isWishlisted ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: widget.isWishlisted ? const Color(0xFFDC2626) : const Color(0xFF111827),
                ),
                label: Text(widget.isWishlisted ? 'Saved' : 'Wishlist'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: widget.detail.stock > 0 ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Icon(
                  widget.detail.stock > 0 ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  color: widget.detail.stock > 0 ? const Color(0xFF059669) : const Color(0xFFDC2626),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.detail.stock > 0 ? 'In Stock (${widget.detail.stock} available)' : 'Out of Stock',
                    style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: widget.detail.stock > 0 ? const Color(0xFF065F46) : const Color(0xFF991B1B),
                        ),
                  ),
                ),
              ],
            ),
          ),
          if (hasVariants) ...[
            const SizedBox(height: 18),
            Text(
              'Select ${widget.detail.variantType == 'colors' ? 'Color' : 'Size'}',
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: widget.detail.variantValues.map((value) {
                final isSelected = widget.selectedVariantValue == value;
                return InkWell(
                  onTap: () => widget.onSelectVariant(value),
                  borderRadius: BorderRadius.circular(999),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Text(
                      value,
                      style: TextStyle(
                        color: isSelected ? Colors.white : const Color(0xFF0F172A),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: widget.isAddingToCart ? null : widget.onAddToCart,
              icon: widget.isAddingToCart
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.shopping_cart_rounded),
              label: const Text('Add to Cart'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailInfoRow(icon: Icons.local_shipping_rounded, label: 'Free delivery for qualifying carts (per seller) over ₱2,000'),
                SizedBox(height: 10),
                _DetailInfoRow(icon: Icons.schedule_rounded, label: 'Estimated delivery: 3-5 business days'),
                SizedBox(height: 10),
                _DetailInfoRow(icon: Icons.restart_alt_rounded, label: '30-day easy returns'),
              ],
            ),
          ),
          const SizedBox(height: 22),
          DefaultTabController(
            length: 2,
            child: Column(
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const TabBar(
                    indicatorSize: TabBarIndicatorSize.tab,
                    indicator: BoxDecoration(
                      color: Color(0xFF2563EB),
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                    labelColor: Colors.white,
                    unselectedLabelColor: Color(0xFF475569),
                    tabs: [
                      Tab(text: 'Description'),
                      Tab(text: 'Reviews'),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 320,
                  child: TabBarView(
                    children: [
                      SingleChildScrollView(
                        child: Text(
                          descriptionText,
                          style: theme.textTheme.bodyMedium?.copyWith(
                                color: const Color(0xFF334155),
                                height: 1.6,
                              ),
                        ),
                      ),
                      widget.detail.reviews.isEmpty
                          ? Center(
                              child: Text(
                                'No reviews yet. Be the first buyer to review this product after purchase.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF64748B),
                                      height: 1.5,
                                    ),
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        widget.detail.averageRating.toStringAsFixed(1),
                                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: List.generate(
                                                5,
                                                (index) => Icon(
                                                  index < widget.detail.averageRating.floor()
                                                      ? Icons.star_rounded
                                                      : Icons.star_border_rounded,
                                                  color: const Color(0xFFF59E0B),
                                                  size: 18,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text('${widget.detail.reviewCount} review${widget.detail.reviewCount == 1 ? '' : 's'}'),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Expanded(
                                  child: ListView.separated(
                                    itemCount: widget.detail.reviews.length,
                                    separatorBuilder: (_, index) => const SizedBox(height: 12),
                                    itemBuilder: (context, index) {
                                      final review = widget.detail.reviews[index];
                                      return Container(
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(20),
                                          border: Border.all(color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    review.reviewerName,
                                                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                                                  ),
                                                ),
                                                Text(
                                                  widget.formatReviewDate(review.createdAt),
                                                  style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            Row(
                                              children: List.generate(
                                                5,
                                                (starIndex) => Icon(
                                                  starIndex < review.rating ? Icons.star_rounded : Icons.star_border_rounded,
                                                  color: const Color(0xFFF59E0B),
                                                  size: 18,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 10),
                                            Text(
                                              review.comment.isEmpty ? 'No written feedback provided.' : review.comment,
                                              style: theme.textTheme.bodyMedium?.copyWith(
                                                    color: const Color(0xFF334155),
                                                    height: 1.55,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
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

class _DetailInfoRow extends StatelessWidget {
  const _DetailInfoRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: const Color(0xFF2563EB)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF334155),
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ],
    );
  }
}

class _ProductImageFallback extends StatelessWidget {
  const _ProductImageFallback({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Icon(icon, size: 40, color: color),
      ),
    );
  }
}

class _ProductDetailSkeleton extends StatelessWidget {
  const _ProductDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x120F172A),
            blurRadius: 18,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            height: 260,
            decoration: BoxDecoration(
              color: const Color(0xFFE5E7EB),
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            height: 22,
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFFE5E7EB),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 18,
            width: 180,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 18),
          Container(
            height: 48,
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFFE5E7EB),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductDetailUnavailableCard extends StatelessWidget {
  const _ProductDetailUnavailableCard();

  @override
  Widget build(BuildContext context) {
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
            child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF2563EB), size: 34),
          ),
          const SizedBox(height: 18),
          Text(
            'Product details are unavailable',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Text(
            'Please pull to refresh or go back to the catalog and try another product.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF64748B),
                  height: 1.5,
                ),
          ),
        ],
      ),
    );
  }
}
