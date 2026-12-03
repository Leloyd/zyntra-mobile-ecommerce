import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraPublicStoreProduct {
  const ZyntraPublicStoreProduct({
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

class ZyntraPublicStorePage extends StatefulWidget {
  const ZyntraPublicStorePage({
    super.key,
    required this.sellerId,
    required this.onOpenProduct,
    this.initialStoreName,
    this.onOpenAccountTab,
    this.onOpenSignupTab,
  });

  final int sellerId;
  final String? initialStoreName;
  final Future<void> Function(ZyntraPublicStoreProduct product) onOpenProduct;
  final VoidCallback? onOpenAccountTab;
  final VoidCallback? onOpenSignupTab;

  @override
  State<ZyntraPublicStorePage> createState() => _ZyntraPublicStorePageState();
}

class _ZyntraPublicStorePageState extends State<ZyntraPublicStorePage> {
  final GlobalKey _productsSectionKey = GlobalKey();

  _StoreSummary? _summary;
  List<ZyntraPublicStoreProduct> _products = const <ZyntraPublicStoreProduct>[];
  _StoreChatContext? _chatContext;
  Set<int> _wishlistedProductIds = <int>{};
  Set<int> _wishlistBusyProductIds = <int>{};
  bool _loading = true;
  bool _messageBusy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    unawaited(_loadData());
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _notice = null;
    });

    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;

    try {
      final summaryFuture = _fetchStoreSummary();
      final productsFuture = _fetchStoreProducts();
      final chatContextFuture = _fetchChatContext(profile);

      final summary = await summaryFuture;
      final products = await productsFuture;
      final chatContext = await chatContextFuture;
      final wishlistedProductIds = await _fetchWishlistProductIds(profile, products);

      if (!mounted) {
        return;
      }

      setState(() {
        _summary = summary;
        _products = products;
        _chatContext = chatContext;
        _wishlistedProductIds = wishlistedProductIds;
        _loading = false;
        if (summary == null && products.isEmpty) {
          _notice = 'This storefront is unavailable right now.';
        }
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _notice = 'Unable to load this storefront right now.';
      });
    }
  }

  Future<_StoreSummary?> _fetchStoreSummary() async {
    try {
      final payload = await Supabase.instance.client.rpc(
        'get_public_store_summary',
        params: {'p_seller_id': widget.sellerId},
      );
      if (payload is! Map) {
        return null;
      }
      final map = Map<String, dynamic>.from(payload);
      return _StoreSummary(
        sellerId: _asInt(map['seller_id']),
        storeName: ((map['store_name'] ?? widget.initialStoreName ?? 'Seller Store').toString().trim().isEmpty
            ? (widget.initialStoreName ?? 'Seller Store')
            : (map['store_name'] ?? widget.initialStoreName ?? 'Seller Store').toString().trim()),
        description: ((map['description'] ?? '').toString().trim().isEmpty
            ? 'Bringing you curated products from a verified seller.'
            : (map['description'] ?? '').toString().trim()),
        addressText: (map['address_text'] ?? '').toString().trim(),
        productsCount: _asInt(map['products_count']),
        inventoryCount: _asInt(map['inventory_count']),
        averageRating: _asDouble(map['average_rating']),
        reviewCount: _asInt(map['review_count']),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<ZyntraPublicStoreProduct>> _fetchStoreProducts() async {
    final client = Supabase.instance.client;
    final productRows = _mapRows(
      await client
          .from('products')
          .select('product_id, product_name, price, status, updated_at')
          .eq('user_id', widget.sellerId)
          .eq('status', 1)
          .order('updated_at', ascending: false),
    );
    if (productRows.isEmpty) {
      return const <ZyntraPublicStoreProduct>[];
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

    final candidatesByProduct = <int, List<Object?>>{};
    for (final row in attachmentRows) {
      final productId = _asInt(row['product_id']);
      final attachment = row['attachment'];
      final rawAttachment = (attachment ?? '').toString().trim();
      if (productId <= 0 || rawAttachment.isEmpty) {
        continue;
      }
      candidatesByProduct.putIfAbsent(productId, () => <Object?>[]).add(attachment);
    }

    final imageByProduct = <int, String>{};
    for (final entry in candidatesByProduct.entries) {
      final sorted = List<Object?>.from(entry.value)
        ..sort((left, right) => _attachmentPriority(right).compareTo(_attachmentPriority(left)));
      for (final attachment in sorted) {
        final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(attachment);
        if (imageUrl == null || imageUrl.isEmpty) {
          continue;
        }
        imageByProduct[entry.key] = imageUrl;
        break;
      }
    }

    return productRows
        .map((row) {
          final productId = _asInt(row['product_id']);
          final name = (row['product_name'] ?? 'Unnamed product').toString().trim();
          return ZyntraPublicStoreProduct(
            id: productId,
            name: name.isEmpty ? 'Unnamed product' : name,
            priceLabel: _formatPrice(_asDouble(row['price'])),
            imageUrl: imageByProduct[productId],
            icon: _iconForProductName(name),
            color: _colorForProduct(productId),
          );
        })
        .where((product) => product.id > 0)
        .toList();
  }

  Future<_StoreChatContext?> _fetchChatContext(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return null;
    }

    final client = Supabase.instance.client;
    try {
      final orderRows = _mapRows(
        await client
            .from('orders')
            .select('order_id, reference, created_at')
            .eq('user_id', profile!.userId)
            .order('created_at', ascending: false),
      );
      if (orderRows.isEmpty) {
        return null;
      }
      final orderIds = orderRows.map((row) => _asInt(row['order_id'])).where((value) => value > 0).toList();
      if (orderIds.isEmpty) {
        return null;
      }
      final suborderRows = _mapRows(
        await client
            .from('order_suborders')
            .select('order_id')
            .eq('seller_id', widget.sellerId)
            .inFilter('order_id', orderIds),
      );
      if (suborderRows.isEmpty) {
        return null;
      }
      final matchingOrderIds = suborderRows.map((row) => _asInt(row['order_id'])).where((value) => value > 0).toSet();
      for (final row in orderRows) {
        final orderId = _asInt(row['order_id']);
        if (!matchingOrderIds.contains(orderId)) {
          continue;
        }
        final reference = (row['reference'] ?? '').toString().trim();
        if (orderId > 0 && reference.isNotEmpty) {
          return _StoreChatContext(orderId: orderId, orderReference: reference);
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<Set<int>> _fetchWishlistProductIds(
    ZyntraSessionProfile? profile,
    List<ZyntraPublicStoreProduct> products,
  ) async {
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0 || products.isEmpty) {
      return <int>{};
    }

    try {
      final productIds = products.map((product) => product.id).where((id) => id > 0).toList();
      if (productIds.isEmpty) {
        return <int>{};
      }
      final rows = _mapRows(
        await Supabase.instance.client
            .from('wishlists')
            .select('product_id')
            .eq('user_id', profile!.userId)
            .inFilter('product_id', productIds),
      );
      return rows.map((row) => _asInt(row['product_id'])).where((id) => id > 0).toSet();
    } catch (_) {
      return <int>{};
    }
  }

  Future<void> _toggleWishlist(ZyntraPublicStoreProduct product) async {
    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (profile == null) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Sign in as a buyer to save products to your wishlist.')),
      );
      return;
    }

    if (profile.role != ZyntraUserRole.buyer || profile.userId <= 0) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Wishlist is available for buyer accounts only.')),
      );
      return;
    }

    if (_wishlistBusyProductIds.contains(product.id)) {
      return;
    }

    final wasWishlisted = _wishlistedProductIds.contains(product.id);
    setState(() {
      _wishlistBusyProductIds = <int>{..._wishlistBusyProductIds, product.id};
      if (wasWishlisted) {
        _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..remove(product.id);
      } else {
        _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..add(product.id);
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
          _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..add(product.id);
        } else {
          _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..remove(product.id);
        }
      });
      messenger?.showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your wishlist right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        if (wasWishlisted) {
          _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..add(product.id);
        } else {
          _wishlistedProductIds = Set<int>.from(_wishlistedProductIds)..remove(product.id);
        }
      });
      messenger?.showSnackBar(
        const SnackBar(content: Text('Unable to update your wishlist right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _wishlistBusyProductIds = Set<int>.from(_wishlistBusyProductIds)..remove(product.id);
        });
      }
    }
  }

  Future<void> _openProduct(ZyntraPublicStoreProduct product) async {
    await widget.onOpenProduct(product);
    if (!mounted) {
      return;
    }
    unawaited(_loadData());
  }

  Future<void> _handleMessageStore() async {
    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (profile == null) {
      Navigator.of(context).pop();
      widget.onOpenAccountTab?.call();
      return;
    }

    if (profile.role != ZyntraUserRole.buyer || profile.userId <= 0) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Messaging sellers is available for buyer accounts only.')),
      );
      return;
    }

    if (_messageBusy) {
      return;
    }

    setState(() {
      _messageBusy = true;
    });

    var chatContext = _chatContext;
    if (chatContext == null) {
      chatContext = await _fetchChatContext(profile);
      if (mounted) {
        setState(() {
          _chatContext = chatContext;
        });
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _messageBusy = false;
    });

    if (chatContext == null) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Place an order from this store first to start messaging in the current app flow.')),
      );
      return;
    }

    final activeChatContext = chatContext;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _StoreConversationPage(
          buyerUserId: profile.userId,
          sellerId: widget.sellerId,
          storeName: _resolvedStoreName,
          orderId: activeChatContext.orderId,
          orderReference: activeChatContext.orderReference,
        ),
      ),
    );
  }

  Future<void> _browseProducts() async {
    final contextForProducts = _productsSectionKey.currentContext;
    if (contextForProducts == null) {
      return;
    }
    await Scrollable.ensureVisible(
      contextForProducts,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  String get _resolvedStoreName =>
      _summary?.storeName ??
      (widget.initialStoreName?.trim().isNotEmpty == true ? widget.initialStoreName!.trim() : 'Seller Store');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summary;

    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(
        title: Text(_resolvedStoreName),
        backgroundColor: const Color(0xFFF6F8FC),
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFEFF6FF), Color(0xFFF8FAFF), Color(0xFFFFFFFF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFFDCE7FB)),
                boxShadow: const [
                  BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'Verified Seller',
                      style: TextStyle(
                        color: Color(0xFF1D4ED8),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _resolvedStoreName,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: const Color(0xFF1D4ED8),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    summary?.description ?? 'Browse products from this seller and reach out after your first order.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF475569),
                      height: 1.5,
                    ),
                  ),
                  if ((summary?.addressText ?? '').isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Text(
                            summary!.addressText,
                            style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 420;
                      const messageBackground = LinearGradient(
                        colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      );
                      const browseBackground = LinearGradient(
                        colors: [Color(0xFFFFFFFF), Color(0xFFF8FBFF)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      );

                      final messageButton = _StoreActionButton(
                        label: 'Message Store',
                        subtitle: _chatContext == null ? 'Chat unlocks after your first order' : 'Open your conversation instantly',
                        icon: _messageBusy ? null : Icons.chat_bubble_outline_rounded,
                        busy: _messageBusy,
                        onTap: _handleMessageStore,
                        background: messageBackground,
                        foregroundColor: Colors.white,
                        borderColor: const Color(0xFF1D4ED8),
                        shadowColor: const Color(0x332563EB),
                      );
                      final browseButton = _StoreActionButton(
                        label: 'Browse Products',
                        subtitle: 'Jump straight into this shop catalog',
                        icon: Icons.storefront_outlined,
                        busy: false,
                        onTap: _browseProducts,
                        background: browseBackground,
                        foregroundColor: Color(0xFF0F172A),
                        borderColor: Color(0xFFD8E4F8),
                        shadowColor: Color(0x140F172A),
                      );

                      if (compact) {
                        return Column(
                          children: [
                            messageButton,
                            const SizedBox(height: 12),
                            browseButton,
                          ],
                        );
                      }

                      return Row(
                        children: [
                          Expanded(child: messageButton),
                          const SizedBox(width: 12),
                          Expanded(child: browseButton),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _StoreMetricCard(
                    label: 'Products',
                    value: '${summary?.productsCount ?? _products.length}',
                    subtitle: 'In catalog',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StoreMetricCard(
                    label: 'Inventory',
                    value: '${summary?.inventoryCount ?? 0}',
                    subtitle: 'Items on hand',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _StoreMetricCard(
                    label: 'Seller Rating',
                    value: (summary?.averageRating ?? 0).toStringAsFixed(1),
                    subtitle: '${summary?.reviewCount ?? 0} reviews',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StoreMetricCard(
                    label: 'Support',
                    value: _chatContext == null ? 'Order First' : 'Chat Ready',
                    subtitle: 'Buyer messaging access',
                  ),
                ),
              ],
            ),
            if (_notice case final notice?) ...[
              const SizedBox(height: 14),
              _StoreNoticeCard(message: notice),
            ],
            const SizedBox(height: 22),
            Container(
              key: _productsSectionKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$_resolvedStoreName Products',
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Browse curated items from this store.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF64748B),
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 30),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (_products.isEmpty)
                    const _StoreEmptyCard(
                      icon: Icons.storefront_outlined,
                      title: 'No products yet',
                      subtitle: 'This store has not listed any products yet. Check back soon.',
                    )
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _products.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 14,
                        mainAxisExtent: 232,
                      ),
                      itemBuilder: (context, index) {
                        final product = _products[index];
                        return _StoreProductCard(
                          product: product,
                          isWishlisted: _wishlistedProductIds.contains(product.id),
                          isWishlistBusy: _wishlistBusyProductIds.contains(product.id),
                          onTap: () => unawaited(_openProduct(product)),
                          onWishlistToggle: () => unawaited(_toggleWishlist(product)),
                        );
                      },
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

class _StoreSummary {
  const _StoreSummary({
    required this.sellerId,
    required this.storeName,
    required this.description,
    required this.addressText,
    required this.productsCount,
    required this.inventoryCount,
    required this.averageRating,
    required this.reviewCount,
  });

  final int sellerId;
  final String storeName;
  final String description;
  final String addressText;
  final int productsCount;
  final int inventoryCount;
  final double averageRating;
  final int reviewCount;
}

class _StoreChatContext {
  const _StoreChatContext({required this.orderId, required this.orderReference});

  final int orderId;
  final String orderReference;
}

class _StoreActionButton extends StatelessWidget {
  const _StoreActionButton({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.busy,
    required this.onTap,
    required this.background,
    required this.foregroundColor,
    required this.borderColor,
    required this.shadowColor,
  });

  final String label;
  final String subtitle;
  final IconData? icon;
  final bool busy;
  final VoidCallback onTap;
  final Gradient background;
  final Color foregroundColor;
  final Color borderColor;
  final Color shadowColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: background,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: borderColor),
            boxShadow: [BoxShadow(color: shadowColor, blurRadius: 16, offset: const Offset(0, 8))],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: foregroundColor.withValues(alpha: foregroundColor == Colors.white ? 0.14 : 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: busy
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: foregroundColor,
                        ),
                      )
                    : Icon(icon, color: foregroundColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: foregroundColor,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: foregroundColor.withValues(alpha: foregroundColor == Colors.white ? 0.82 : 0.7),
                            height: 1.35,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward_rounded, color: foregroundColor.withValues(alpha: 0.92), size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreMetricCard extends StatelessWidget {
  const _StoreMetricCard({required this.label, required this.value, required this.subtitle});

  final String label;
  final String value;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x100F172A), blurRadius: 16, offset: Offset(0, 8))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
          const SizedBox(height: 8),
          Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
        ],
      ),
    );
  }
}

class _StoreProductCard extends StatelessWidget {
  const _StoreProductCard({
    required this.product,
    required this.isWishlisted,
    required this.isWishlistBusy,
    required this.onTap,
    required this.onWishlistToggle,
  });

  final ZyntraPublicStoreProduct product;
  final bool isWishlisted;
  final bool isWishlistBusy;
  final VoidCallback onTap;
  final VoidCallback onWishlistToggle;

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
            boxShadow: const [BoxShadow(color: Color(0x100F172A), blurRadius: 16, offset: Offset(0, 8))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Container(
                    height: 144,
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [product.color.withValues(alpha: 0.16), product.color.withValues(alpha: 0.05)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: product.imageUrl == null || product.imageUrl!.isEmpty
                          ? Icon(product.icon, size: 42, color: product.color)
                          : Image.network(
                              product.imageUrl!,
                              fit: BoxFit.contain,
                              errorBuilder: (context, error, stackTrace) => Icon(product.icon, size: 42, color: product.color),
                            ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Material(
                      color: Colors.white,
                      elevation: 6,
                      shadowColor: const Color(0x160F172A),
                      shape: const CircleBorder(),
                      child: IconButton(
                        onPressed: isWishlistBusy ? null : onWishlistToggle,
                        splashRadius: 20,
                        iconSize: 18,
                        icon: isWishlistBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                isWishlisted ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: isWishlisted ? const Color(0xFFDC2626) : const Color(0xFF111827),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.3),
                      ),
                      const SizedBox(height: 6),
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreEmptyCard extends StatelessWidget {
  const _StoreEmptyCard({required this.icon, required this.title, required this.subtitle});

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: Column(
        children: [
          Icon(icon, size: 38, color: const Color(0xFF94A3B8)),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _StoreNoticeCard extends StatelessWidget {
  const _StoreNoticeCard({required this.message});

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
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF1E3A8A), height: 1.45),
      ),
    );
  }
}

class _StoreConversationPage extends StatefulWidget {
  const _StoreConversationPage({
    required this.buyerUserId,
    required this.sellerId,
    required this.storeName,
    required this.orderId,
    required this.orderReference,
  });

  final int buyerUserId;
  final int sellerId;
  final String storeName;
  final int orderId;
  final String orderReference;

  @override
  State<_StoreConversationPage> createState() => _StoreConversationPageState();
}

class _StoreConversationPageState extends State<_StoreConversationPage> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;

  int? _conversationId;
  List<_StoreConversationMessage> _messages = const <_StoreConversationMessage>[];
  bool _loading = true;
  bool _sending = false;
  bool _refreshing = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeConversation());
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_conversationId == null || _refreshing || _sending) {
        return;
      }
      unawaited(_reloadMessages(silent: true));
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _initializeConversation() async {
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final conversationId = await _ensureConversation();
      final messages = await _fetchMessages(conversationId);
      if (!mounted) {
        return;
      }
      setState(() {
        _conversationId = conversationId;
        _messages = messages;
        _loading = false;
      });
      _scheduleScrollToBottom(animated: false);
      unawaited(_markMessagesRead(conversationId));
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorText = error.message.isEmpty ? 'Unable to load this conversation right now.' : error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorText = 'Unable to load this conversation right now.';
      });
    }
  }

  Future<int> _ensureConversation() async {
    final client = Supabase.instance.client;
    final rows = _mapRows(
      await client
          .from('conversations')
          .select('conversation_id, buyer_id, seller_id, order_id')
          .eq('buyer_id', widget.buyerUserId)
          .eq('seller_id', widget.sellerId)
          .eq('order_id', widget.orderId)
          .order('conversation_id', ascending: true)
          .limit(1),
    );
    if (rows.isNotEmpty) {
      return _asInt(rows.first['conversation_id']);
    }
    final inserted = Map<String, dynamic>.from(
      await client
          .from('conversations')
          .insert({
            'buyer_id': widget.buyerUserId,
            'seller_id': widget.sellerId,
            'order_id': widget.orderId,
          })
          .select('conversation_id')
          .single(),
    );
    return _asInt(inserted['conversation_id']);
  }

  Future<List<_StoreConversationMessage>> _fetchMessages(int conversationId) async {
    final rows = _mapRows(
      await Supabase.instance.client
          .from('conversation_messages')
          .select('message_id, conversation_id, sender_id, message_text, is_read, read_at, created_at')
          .eq('conversation_id', conversationId)
          .order('message_id', ascending: true),
    );
    return rows.map(_StoreConversationMessage.fromMap).toList();
  }

  Future<void> _reloadMessages({bool silent = false}) async {
    final conversationId = _conversationId;
    if (conversationId == null || _refreshing) {
      return;
    }
    _refreshing = true;
    try {
      final messages = await _fetchMessages(conversationId);
      if (!mounted) {
        return;
      }
      final previousCount = _messages.length;
      setState(() {
        _messages = messages;
        if (!silent) {
          _errorText = null;
        }
      });
      if (messages.length != previousCount) {
        _scheduleScrollToBottom(animated: true);
      }
      unawaited(_markMessagesRead(conversationId));
    } catch (_) {
      if (!mounted || silent) {
        return;
      }
      setState(() {
        _errorText = 'Unable to refresh messages right now.';
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _markMessagesRead(int conversationId) async {
    try {
      await Supabase.instance.client
          .from('conversation_messages')
          .update({'is_read': 1, 'read_at': DateTime.now().toIso8601String()})
          .eq('conversation_id', conversationId)
          .neq('sender_id', widget.buyerUserId)
          .eq('is_read', 0);
    } catch (_) {
      return;
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (_sending) {
      return;
    }
    if (text.isEmpty) {
      _showSnack('Type a message before sending.');
      return;
    }
    final conversationId = _conversationId;
    if (conversationId == null) {
      return;
    }
    FocusScope.of(context).unfocus();
    _messageController.clear();
    setState(() {
      _sending = true;
      _errorText = null;
    });
    try {
      final inserted = Map<String, dynamic>.from(
        await Supabase.instance.client
            .from('conversation_messages')
            .insert({
              'conversation_id': conversationId,
              'sender_id': widget.buyerUserId,
              'message_text': text,
            })
            .select('message_id, conversation_id, sender_id, message_text, is_read, read_at, created_at')
            .single(),
      );
      await Supabase.instance.client
          .from('conversations')
          .update({'updated_at': DateTime.now().toIso8601String()})
          .eq('conversation_id', conversationId);
      if (!mounted) {
        return;
      }
      setState(() {
        _messages = <_StoreConversationMessage>[
          ..._messages,
          _StoreConversationMessage.fromMap(inserted),
        ];
        _sending = false;
      });
      _scheduleScrollToBottom(animated: true);
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      setState(() {
        _sending = false;
        _errorText = error.message.isEmpty ? 'Unable to send your message right now.' : error.message;
      });
      _showSnack(_errorText!);
    } catch (_) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      setState(() {
        _sending = false;
        _errorText = 'Unable to send your message right now.';
      });
      _showSnack('Unable to send your message right now.');
    }
  }

  void _scheduleScrollToBottom({required bool animated}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final offset = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(
          offset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(offset);
      }
    });
  }

  void _showSnack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !messenger.mounted) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(title: Text('Chat with ${widget.storeName}')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.storeName, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                      'Using order #${widget.orderReference} for chat access',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : Column(
                      children: [
                        if (_errorText case final error?)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: _StoreNoticeCard(message: error),
                          ),
                        Expanded(
                          child: RefreshIndicator(
                            onRefresh: () => _reloadMessages(silent: false),
                            child: ListView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                              itemCount: _messages.isEmpty ? 1 : _messages.length,
                              itemBuilder: (context, index) {
                                if (_messages.isEmpty) {
                                  return const Padding(
                                    padding: EdgeInsets.only(top: 80),
                                    child: _StoreEmptyCard(
                                      icon: Icons.chat_bubble_outline_rounded,
                                      title: 'No messages yet',
                                      subtitle: 'Start the conversation with this store.',
                                    ),
                                  );
                                }
                                final message = _messages[index];
                                final isCurrentUser = message.senderId == widget.buyerUserId;
                                return Align(
                                  alignment: isCurrentUser ? Alignment.centerRight : Alignment.centerLeft,
                                  child: Container(
                                    margin: EdgeInsets.only(bottom: index == _messages.length - 1 ? 0 : 12),
                                    padding: const EdgeInsets.all(14),
                                    constraints: const BoxConstraints(maxWidth: 280),
                                    decoration: BoxDecoration(
                                      color: isCurrentUser ? const Color(0xFF2563EB) : Colors.white,
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          isCurrentUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          message.messageText,
                                          style: TextStyle(
                                            color: isCurrentUser ? Colors.white : const Color(0xFF0F172A),
                                            height: 1.45,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _formatMessageTime(message.createdAt),
                                          style: TextStyle(
                                            color: isCurrentUser ? Colors.white70 : const Color(0xFF64748B),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            boxShadow: [BoxShadow(color: Color(0x120F172A), blurRadius: 14, offset: Offset(0, -6))],
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _messageController,
                                  textCapitalization: TextCapitalization.sentences,
                                  textInputAction: TextInputAction.send,
                                  minLines: 1,
                                  maxLines: 4,
                                  decoration: InputDecoration(
                                    hintText: 'Type your message',
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      borderSide: const BorderSide(color: Color(0xFF2563EB)),
                                    ),
                                  ),
                                  onSubmitted: (_) => _sendMessage(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilledButton(
                                onPressed: _sending ? null : _sendMessage,
                                style: FilledButton.styleFrom(
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                                ),
                                child: _sending
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.send_rounded),
                              ),
                            ],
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

class _StoreConversationMessage {
  const _StoreConversationMessage({
    required this.messageId,
    required this.senderId,
    required this.messageText,
    required this.createdAt,
  });

  factory _StoreConversationMessage.fromMap(Map<String, dynamic> map) {
    return _StoreConversationMessage(
      messageId: _asInt(map['message_id']),
      senderId: _asInt(map['sender_id']),
      messageText: (map['message_text'] ?? '').toString().trim(),
      createdAt: _asDateTime(map['created_at']),
    );
  }

  final int messageId;
  final int senderId;
  final String messageText;
  final DateTime? createdAt;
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

DateTime? _asDateTime(Object? value) {
  if (value == null) {
    return null;
  }
  return DateTime.tryParse(value.toString());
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

String _formatMessageTime(DateTime? value) {
  if (value == null) {
    return 'Just now';
  }
  const months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final meridiem = value.hour >= 12 ? 'PM' : 'AM';
  return '${months[value.month - 1]} ${value.day}, ${value.year} · $hour:$minute $meridiem';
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
