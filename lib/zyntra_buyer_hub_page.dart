import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_buyer_address_editor.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_product_detail_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraBuyerHubPage extends StatefulWidget {
  const ZyntraBuyerHubPage({super.key, this.onOpenTrackOrdersTab});

  final VoidCallback? onOpenTrackOrdersTab;

  @override
  State<ZyntraBuyerHubPage> createState() => _ZyntraBuyerHubPageState();
}

class _ZyntraBuyerHubPageState extends State<ZyntraBuyerHubPage> {
  _BuyerHubData? _data;
  bool _loading = true;
  String _sessionKey = '';
  int _selectedSection = 0;
  int _wishlistRevision = -1;
  final Set<int> _busyWishlistProductIds = <int>{};
  final Set<int> _busyCartItemIds = <int>{};
  bool _checkoutBusy = false;
  bool _savingAddress = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final nextKey = '${profile?.authUserId ?? 'guest'}:${profile?.role.id ?? 0}';
    final shouldReloadForSession = _sessionKey != nextKey || (_data == null && !_loading);
    final shouldReloadForWishlist = _wishlistRevision != session.wishlistRevision;
    _wishlistRevision = session.wishlistRevision;
    if (!shouldReloadForSession && !shouldReloadForWishlist && (_data != null || _loading)) {
      return;
    }
    _sessionKey = nextKey;
    unawaited(_loadData(profile: profile));
  }

  Future<void> _loadData({ZyntraSessionProfile? profile}) async {
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }

    final data = await _fetchData(profile);
    if (!mounted) {
      return;
    }

    setState(() {
      _data = data;
      _loading = false;
    });
  }

  Future<_BuyerHubData> _fetchData(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return const _BuyerHubData(
        notice: 'Buyer tools are available once you sign in with a buyer account.',
        wishlistItems: <_BuyerWishlistItem>[],
        cartItems: <_BuyerCartItem>[],
        cartPricing: _BuyerCartPricingSnapshot.empty(),
      );
    }

    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> wishlistRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> cartRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> productRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> attachmentRows = const <Map<String, dynamic>>[];
    var cartPricing = const _BuyerCartPricingSnapshot.empty();

    try {
      final rows = await client
          .from('wishlists')
          .select('product_id, created_at')
          .eq('user_id', profile!.userId)
          .order('created_at', ascending: false);
      wishlistRows = _mapRows(rows);
    } catch (_) {
      notice = 'Wishlist items are unavailable right now.';
    }

    try {
      final rows = await client
          .from('order_items')
          .select('order_items_id, product_id, quantity, variant_type, variant_value, reference, status')
          .eq('user_id', profile!.userId)
          .eq('status', 1)
          .order('order_items_id', ascending: false);
      cartRows = _mapRows(rows)
          .where((row) {
            final reference = (row['reference'] ?? '').toString().trim();
            return reference.isEmpty;
          })
          .toList();
    } catch (_) {
      notice ??= 'Cart items are unavailable right now.';
    }

    try {
      cartPricing = await _fetchCartPricingSnapshot();
    } catch (_) {
      if (cartRows.isNotEmpty) {
        notice ??= 'Cart pricing is unavailable right now.';
      }
    }

    final productIds = <int>{
      ...wishlistRows.map((row) => _asInt(row['product_id'])).where((value) => value > 0),
      ...cartRows.map((row) => _asInt(row['product_id'])).where((value) => value > 0),
    }.toList();

    if (productIds.isNotEmpty) {
      try {
        final rows = await client
            .from('products')
            .select('product_id, user_id, product_name, description, price, qty, status, variant_type, variant_values')
            .inFilter('product_id', productIds);
        productRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Product information is unavailable right now.';
      }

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
    }

    final imagesByProduct = await _resolveImagesByProduct(attachmentRows);

    final productsById = <int, _BuyerProductItem>{};
    for (final row in productRows) {
      final productId = _asInt(row['product_id']);
      if (productId <= 0 || _asInt(row['status']) != 1) {
        continue;
      }
      final name = (row['product_name'] ?? 'Unnamed product').toString().trim();
      final variantType = _normalizeVariantType((row['variant_type'] ?? 'none').toString());
      final variantValues = ((row['variant_values'] ?? '').toString())
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList();
      productsById[productId] = _BuyerProductItem(
        id: productId,
        sellerId: _asInt(row['user_id']),
        name: name.isEmpty ? 'Unnamed product' : name,
        description: (row['description'] ?? '').toString(),
        rawPrice: _asDouble(row['price']),
        formattedPrice: _formatPrice(_asDouble(row['price'])),
        stock: _asInt(row['qty']),
        imageUrl: imagesByProduct[productId],
        accent: _colorForProduct(productId),
        icon: _iconForProductName(name),
        variantType: variantType,
        variantValues: variantValues,
      );
    }

    final wishlistItems = wishlistRows
        .map((row) {
          final productId = _asInt(row['product_id']);
          final product = productsById[productId];
          if (product == null) {
            return null;
          }
          return _BuyerWishlistItem(
            product: product,
            createdAt: _parseDateTime(row['created_at']),
          );
        })
        .whereType<_BuyerWishlistItem>()
        .toList();

    final cartItems = cartRows
        .map((row) {
          final orderItemId = _asInt(row['order_items_id']);
          final productId = _asInt(row['product_id']);
          final product = productsById[productId];
          if (orderItemId <= 0 || product == null) {
            return null;
          }
          final quantity = _asInt(row['quantity']).clamp(1, 9999);
          final variantType = _normalizeVariantType((row['variant_type'] ?? 'none').toString());
          final variantValue = (row['variant_value'] ?? '').toString().trim();
          return _BuyerCartItem(
            orderItemId: orderItemId,
            product: product,
            quantity: quantity,
            variantType: variantType,
            variantValue: variantValue.isEmpty ? null : variantValue,
          );
        })
        .whereType<_BuyerCartItem>()
        .toList();

    return _BuyerHubData(
      notice: notice,
      wishlistItems: wishlistItems,
      cartItems: cartItems,
      cartPricing: cartPricing,
    );
  }

  Future<Map<int, String>> _resolveImagesByProduct(List<Map<String, dynamic>> attachmentRows) async {
    final candidatesByProductId = <int, List<Object?>>{};
    for (final row in attachmentRows) {
      final productId = _asInt(row['product_id']);
      final attachment = row['attachment'];
      final rawAttachment = (attachment ?? '').toString().trim();
      if (productId <= 0 || rawAttachment.isEmpty) {
        continue;
      }
      candidatesByProductId.putIfAbsent(productId, () => <Object?>[]).add(attachment);
    }

    final imageByProductId = <int, String>{};
    for (final entry in candidatesByProductId.entries) {
      final candidates = List<Object?>.from(entry.value)
        ..sort((left, right) => _attachmentPriority(right).compareTo(_attachmentPriority(left)));
      for (final attachment in candidates) {
        final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(attachment);
        if (imageUrl == null || imageUrl.isEmpty) {
          continue;
        }
        imageByProductId[entry.key] = imageUrl;
        break;
      }
    }
    return imageByProductId;
  }

  Future<_BuyerCartPricingSnapshot> _fetchCartPricingSnapshot() async {
    final payload = await Supabase.instance.client.rpc('buyer_cart_pricing_snapshot');
    return _parseCartPricingSnapshot(payload);
  }

  _BuyerCartPricingSnapshot _parseCartPricingSnapshot(dynamic payload) {
    if (payload is! Map) {
      return const _BuyerCartPricingSnapshot.empty();
    }
    final map = Map<String, dynamic>.from(payload);
    final breakdownRows = _mapRows(map['shipping_breakdown']);
    return _BuyerCartPricingSnapshot(
      subtotal: _asDouble(map['subtotal']),
      shippingFee: _asDouble(map['shipping_fee']),
      taxAmount: _asDouble(map['tax_amount']),
      totalAmount: _asDouble(map['total_amount']),
      freeShippingThreshold: _asDouble(map['free_shipping_threshold']),
      isShippingFree: _asBool(map['is_shipping_free']),
      shippingBreakdown: breakdownRows
          .map(
            (row) => _BuyerSellerShippingEntry(
              sellerId: _asInt(row['seller_id']),
              storeName: ((row['store_name'] ?? '').toString().trim().isEmpty
                  ? 'Seller'
                  : (row['store_name'] ?? '').toString().trim()),
              shippingFee: _asDouble(row['shipping_fee']),
              subtotal: _asDouble(row['subtotal']),
              reason: (row['reason'] ?? '').toString().trim(),
            ),
          )
          .toList(),
    );
  }

  Future<void> _removeWishlist(_BuyerWishlistItem item) async {
    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return;
    }

    setState(() {
      _busyWishlistProductIds.add(item.product.id);
    });

    try {
      await Supabase.instance.client
          .from('wishlists')
          .delete()
          .eq('user_id', profile!.userId)
          .eq('product_id', item.product.id);
      await _loadData(profile: profile);
      if (!mounted) {
        return;
      }
      ZyntraSessionScope.read(context).notifyWishlistChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Removed from wishlist.')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your wishlist right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update your wishlist right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyWishlistProductIds.remove(item.product.id);
        });
      }
    }
  }

  Future<bool> _editBuyerAddress() async {
    if (_savingAddress) {
      return false;
    }

    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return false;
    }

    final draft = await showZyntraBuyerAddressEditor(
      context,
      initialAddress: profile?.addressProfile,
      title: 'Shipping Address',
      subtitle: 'Use this delivery address for buyer checkout and order tracking.',
      submitLabel: profile?.addressProfile?.formattedAddress == null ? 'Add Address' : 'Save Address',
    );
    if (draft == null) {
      return false;
    }

    if (!mounted) {
      return false;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);

    if (mounted) {
      setState(() {
        _savingAddress = true;
      });
    }

    try {
      await Supabase.instance.client.rpc('buyer_save_address', params: draft.toRpcParams());
      await session.refresh();
      await _loadData(profile: session.profile);
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Shipping address saved.')),
        );
      }
      return true;
    } on PostgrestException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to save your address right now.' : error.message)),
        );
      }
      return false;
    } catch (_) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to save your address right now.')),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _savingAddress = false;
        });
      }
    }
  }

  Future<void> _startCheckout(List<_BuyerCartItem> items) async {
    final session = ZyntraSessionScope.read(context);
    var profile = session.profile;
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return;
    }

    if (_checkoutBusy || items.isEmpty) {
      return;
    }

    var shippingAddress = profile?.addressProfile?.formattedAddress;
    if (shippingAddress == null || shippingAddress.isEmpty) {
      final saved = await _editBuyerAddress();
      if (!saved) {
        return;
      }
      if (!mounted) {
        return;
      }
      profile = session.profile;
      shippingAddress = profile?.addressProfile?.formattedAddress;
      if (shippingAddress == null || shippingAddress.isEmpty) {
        return;
      }
    }
    final checkoutShippingAddress = shippingAddress;

    final pricing = await _fetchCartPricingSnapshot();
    if (!mounted) {
      return;
    }
    final subtotal = pricing.subtotal > 0 ? pricing.subtotal : items.fold<double>(0, (sum, item) => sum + item.totalPrice);
    final totalLabel = _formatPrice(pricing.totalAmount > 0 ? pricing.totalAmount : subtotal);
    final thresholdNote = 'Free shipping per seller subtotal at ${_formatWholePeso(pricing.freeShippingThreshold > 0 ? pricing.freeShippingThreshold : 2000)} and above';
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Complete Checkout',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                'Review your order summary before placing it.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
              ),
              const SizedBox(height: 18),
              _BuyerCheckoutInfoCard(
                title: 'Shipping Address',
                icon: Icons.location_on_outlined,
                child: Text(
                  checkoutShippingAddress,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
              ),
              const SizedBox(height: 12),
              _BuyerCheckoutInfoCard(
                title: 'Payment Method',
                icon: Icons.payments_outlined,
                child: const Text('Cash on Delivery'),
              ),
              const SizedBox(height: 12),
              _BuyerCheckoutInfoCard(
                title: 'Order Summary',
                icon: Icons.receipt_long_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BuyerSummaryRow(label: 'Items', value: '${items.length}'),
                    const SizedBox(height: 8),
                    _BuyerSummaryRow(label: 'Subtotal', value: _formatPrice(subtotal)),
                    if (pricing.shippingBreakdown.isNotEmpty)
                      for (final entry in pricing.shippingBreakdown) ...[
                        const SizedBox(height: 8),
                        _BuyerSummaryRow(
                          label: 'Shipping · ${entry.storeName}',
                          value: entry.shippingFee == 0 ? 'Free' : _formatPrice(entry.shippingFee),
                        ),
                      ]
                    else ...[
                      const SizedBox(height: 8),
                      _BuyerSummaryRow(
                        label: 'Shipping',
                        value: pricing.shippingFee == 0 ? 'Free' : _formatPrice(pricing.shippingFee),
                      ),
                    ],
                    const SizedBox(height: 8),
                    _BuyerSummaryRow(label: 'Convenience Fee', value: _formatPrice(pricing.taxAmount)),
                    const SizedBox(height: 8),
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    _BuyerSummaryRow(label: 'Total', value: totalLabel, emphasized: true),
                    const SizedBox(height: 10),
                    Text(
                      thresholdNote,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF64748B),
                            height: 1.45,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(true),
                  icon: const Icon(Icons.lock_outline_rounded),
                  label: Text('Place Order · $totalLabel'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _checkoutBusy = true;
    });

    try {
      final response = await Supabase.instance.client.rpc(
        'checkout_buyer_cart',
        params: {'payment_method': 'cod'},
      );
      final payload = response is Map ? Map<String, dynamic>.from(response) : <String, dynamic>{};
      final reference = (payload['reference'] ?? '').toString().trim();
      await _loadData(profile: profile);
      if (!mounted) {
        return;
      }
      session.notifyOrdersChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reference.isEmpty ? 'Checkout successful.' : 'Checkout successful. Order #$reference is ready to track.',
          ),
        ),
      );
      widget.onOpenTrackOrdersTab?.call();
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to complete checkout right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to complete checkout right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _checkoutBusy = false;
        });
      }
    }
  }

  Future<void> _editCartQuantity(_BuyerCartItem item) async {
    if (_busyCartItemIds.contains(item.orderItemId)) {
      return;
    }

    final controller = TextEditingController(text: '${item.quantity}');

    try {
      final nextQuantity = await showDialog<int>(
        context: context,
        builder: (dialogContext) {
          String? errorText;

          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                title: const Text('Update quantity'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Available stock: ${item.product.stock}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: 'Quantity',
                        errorText: errorText,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      final parsedQuantity = int.tryParse(controller.text.trim());
                      if (parsedQuantity == null || parsedQuantity <= 0) {
                        setDialogState(() {
                          errorText = 'Enter a quantity greater than 0.';
                        });
                        return;
                      }
                      if (item.product.stock <= 0) {
                        setDialogState(() {
                          errorText = 'This product is currently out of stock.';
                        });
                        return;
                      }
                      if (parsedQuantity > item.product.stock) {
                        setDialogState(() {
                          errorText = 'Only ${item.product.stock} item${item.product.stock == 1 ? '' : 's'} available.';
                        });
                        return;
                      }
                      Navigator.of(dialogContext).pop(parsedQuantity);
                    },
                    child: const Text('Update'),
                  ),
                ],
              );
            },
          );
        },
      );

      if (!mounted || nextQuantity == null) {
        return;
      }

      await _changeCartQuantity(item, nextQuantity);
    } finally {
      controller.dispose();
    }
  }

  Future<void> _moveWishlistToCart(_BuyerWishlistItem item) async {
    final session = ZyntraSessionScope.read(context);
    final profile = session.profile;
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return;
    }

    if (item.product.variantType != 'none') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose this product variant from the Home page before adding it to cart.')),
      );
      return;
    }

    if (item.product.stock <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This product is currently out of stock.')),
      );
      return;
    }

    setState(() {
      _busyWishlistProductIds.add(item.product.id);
    });

    try {
      await _addProductToCart(
        profile: profile!,
        product: item.product,
        quantity: 1,
      );
      await Supabase.instance.client
          .from('wishlists')
          .delete()
          .eq('user_id', profile.userId)
          .eq('product_id', item.product.id);
      await _loadData(profile: profile);
      if (!mounted) {
        return;
      }
      ZyntraSessionScope.read(context).notifyWishlistChanged();
      setState(() {
        _selectedSection = 1;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Item moved to cart.')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to move this item to cart right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to move this item to cart right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyWishlistProductIds.remove(item.product.id);
        });
      }
    }
  }

  Future<void> _openProductDetail(_BuyerProductItem product, {required bool initiallyWishlisted}) async {
    final profile = ZyntraSessionScope.read(context).profile;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ZyntraProductDetailPage(
          productId: product.id,
          productName: product.name,
          priceLabel: product.formattedPrice,
          imageUrl: product.imageUrl,
          icon: product.icon,
          color: product.accent,
          initiallyWishlisted: initiallyWishlisted,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    await _loadData(profile: profile);
  }

  Future<void> _addProductToCart({
    required ZyntraSessionProfile profile,
    required _BuyerProductItem product,
    required int quantity,
    String? variantValue,
  }) async {
    final client = Supabase.instance.client;
    final normalizedVariantType = product.variantType == 'sizes' || product.variantType == 'colors' ? product.variantType : 'none';
    final normalizedVariantValue = (variantValue ?? '').trim();
    final maxQuantity = product.stock.clamp(0, 9999);

    if (maxQuantity <= 0) {
      return;
    }

    final rows = await client
        .from('order_items')
        .select('order_items_id, quantity, variant_type, variant_value, reference')
        .eq('user_id', profile.userId)
        .eq('product_id', product.id)
        .eq('status', 1);
    final existingRows = _mapRows(rows).where((row) {
      final reference = (row['reference'] ?? '').toString().trim();
      if (reference.isNotEmpty) {
        return false;
      }
      final rowVariantType = _normalizeVariantType((row['variant_type'] ?? 'none').toString());
      final rowVariantValue = (row['variant_value'] ?? '').toString().trim();
      return rowVariantType == normalizedVariantType && rowVariantValue == normalizedVariantValue;
    }).toList();

    if (existingRows.isNotEmpty) {
      final currentQuantity = _asInt(existingRows.first['quantity']);
      final nextQuantity = (currentQuantity + quantity).clamp(1, maxQuantity);
      if (nextQuantity == currentQuantity) {
        return;
      }
      await client
          .from('order_items')
          .update({'quantity': nextQuantity})
          .eq('order_items_id', _asInt(existingRows.first['order_items_id']))
          .eq('user_id', profile.userId);
      return;
    }

    await client.from('order_items').insert({
      'product_id': product.id,
      'user_id': profile.userId,
      'quantity': quantity.clamp(1, maxQuantity),
      'reference': '',
      'status': 1,
      'variant_type': normalizedVariantType,
      'variant_value': normalizedVariantValue.isEmpty ? null : normalizedVariantValue,
    });
  }

  Future<void> _changeCartQuantity(_BuyerCartItem item, int nextQuantity) async {
    if (nextQuantity <= 0) {
      await _removeCartItem(item);
      return;
    }

    final profile = ZyntraSessionScope.read(context).profile;
    final maxQuantity = item.product.stock.clamp(0, 9999);
    final requestedBeyondStock = nextQuantity > maxQuantity;

    if (maxQuantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This product is currently out of stock.')),
      );
      return;
    }

    final cappedQuantity = nextQuantity.clamp(1, maxQuantity);
    if (cappedQuantity == item.quantity) {
      if (requestedBeyondStock) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Only ${item.product.stock} item${item.product.stock == 1 ? '' : 's'} available in stock.')),
        );
      }
      return;
    }

    setState(() {
      _busyCartItemIds.add(item.orderItemId);
    });

    try {
      await Supabase.instance.client
          .from('order_items')
          .update({'quantity': cappedQuantity})
          .eq('order_items_id', item.orderItemId);
      await _loadData(profile: profile);
      if (!mounted) {
        return;
      }
      if (requestedBeyondStock) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Quantity adjusted to available stock (${item.product.stock}).')),
        );
      }
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update this cart item right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update this cart item right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyCartItemIds.remove(item.orderItemId);
        });
      }
    }
  }

  Future<void> _removeCartItem(_BuyerCartItem item) async {
    final profile = ZyntraSessionScope.read(context).profile;

    setState(() {
      _busyCartItemIds.add(item.orderItemId);
    });

    try {
      await Supabase.instance.client.from('order_items').delete().eq('order_items_id', item.orderItemId);
      await _loadData(profile: profile);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Removed from cart.')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to remove this cart item right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to remove this cart item right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyCartItemIds.remove(item.orderItemId);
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

  bool _asBool(Object? value) {
    if (value is bool) {
      return value;
    }
    final normalized = (value ?? '').toString().trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 't' || normalized == 'yes';
  }

  DateTime? _parseDateTime(Object? value) {
    if (value == null) {
      return null;
    }
    return DateTime.tryParse(value.toString());
  }

  String _normalizeVariantType(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'sizes' || normalized == 'colors') {
      return normalized;
    }
    return 'none';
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

  String _formatWholePeso(double value) {
    final whole = value.round();
    final digits = whole.toString();
    final buffer = StringBuffer();
    for (var index = 0; index < digits.length; index += 1) {
      final remaining = digits.length - index;
      buffer.write(digits[index]);
      if (remaining > 1 && remaining % 3 == 1) {
        buffer.write(',');
      }
    }
    return '₱${buffer.toString()}';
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final data = _data;
    final wishlistItems = data?.wishlistItems ?? const <_BuyerWishlistItem>[];
    final cartItems = data?.cartItems ?? const <_BuyerCartItem>[];
    final cartPricing = data?.cartPricing ?? const _BuyerCartPricingSnapshot.empty();
    final fallbackSubtotal = cartItems.fold<double>(0, (sum, item) => sum + item.totalPrice);
    final subtotal = cartPricing.subtotal > 0 ? cartPricing.subtotal : fallbackSubtotal;
    final cartTotal = cartPricing.totalAmount > 0 ? cartPricing.totalAmount : subtotal;
    final freeShippingNote =
        'Free shipping per seller subtotal at ${_formatWholePeso(cartPricing.freeShippingThreshold > 0 ? cartPricing.freeShippingThreshold : 2000)} and above';

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _loadData(profile: ZyntraSessionScope.read(context).profile),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1D4ED8), Color(0xFF2563EB), Color(0xFF60A5FA)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x221D4ED8),
                        blurRadius: 24,
                        offset: Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.favorite_rounded, color: Colors.white),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Saved Products & Cart',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Keep your favorites close, review your active cart, and get ready to check out on mobile.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.88),
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          _BuyerHubStatChip(label: 'Wishlist', value: '${wishlistItems.length}'),
                          _BuyerHubStatChip(label: 'Cart Items', value: '${cartItems.length}'),
                          _BuyerHubStatChip(label: 'Cart Total', value: _formatPrice(cartTotal)),
                        ],
                      ),
                    ],
                  ),
                ),
                if (data?.notice case final notice?) ...[
                  const SizedBox(height: 14),
                  _BuyerNoticeCard(message: notice),
                ],
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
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
                      Expanded(
                        child: _BuyerHubSegmentButton(
                          label: 'Wishlist',
                          icon: Icons.favorite_rounded,
                          active: _selectedSection == 0,
                          count: wishlistItems.length,
                          onTap: () {
                            setState(() {
                              _selectedSection = 0;
                            });
                          },
                        ),
                      ),
                      Expanded(
                        child: _BuyerHubSegmentButton(
                          label: 'Cart',
                          icon: Icons.shopping_cart_rounded,
                          active: _selectedSection == 1,
                          count: cartItems.length,
                          onTap: () {
                            setState(() {
                              _selectedSection = 1;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                if (_loading && data == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_selectedSection == 0)
                  _BuyerWishlistSection(
                    items: wishlistItems,
                    busyProductIds: _busyWishlistProductIds,
                    onOpenProduct: (item) => _openProductDetail(item.product, initiallyWishlisted: true),
                    onRemove: _removeWishlist,
                    onMoveToCart: _moveWishlistToCart,
                  )
                else
                  _BuyerCartSection(
                    items: cartItems,
                    cartPricing: cartPricing,
                    formatPrice: _formatPrice,
                    freeShippingNote: freeShippingNote,
                    shippingAddress: profile?.addressProfile?.formattedAddress,
                    shippingNotes: profile?.addressProfile?.otherNotes,
                    addressBusy: _savingAddress,
                    busyCartItemIds: _busyCartItemIds,
                    checkoutBusy: _checkoutBusy,
                    onOpenProduct: (item) => _openProductDetail(item.product, initiallyWishlisted: false),
                    onIncrease: (item) => _changeCartQuantity(item, item.quantity + 1),
                    onDecrease: (item) => _changeCartQuantity(item, item.quantity - 1),
                    onEditQuantity: _editCartQuantity,
                    onEditAddress: _editBuyerAddress,
                    onCheckout: () => _startCheckout(cartItems),
                    onRemove: _removeCartItem,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BuyerCartAddressCard extends StatelessWidget {
  const _BuyerCartAddressCard({
    required this.address,
    required this.notes,
    required this.busy,
    required this.onEditAddress,
  });

  final String? address;
  final String? notes;
  final bool busy;
  final VoidCallback onEditAddress;

  @override
  Widget build(BuildContext context) {
    final hasAddress = (address ?? '').trim().isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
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
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.location_on_outlined, color: Color(0xFF2563EB)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shipping Address',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasAddress ? 'Used for buyer checkout and delivery.' : 'Add your delivery address before checkout.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            hasAddress ? address! : 'No address saved yet.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF0F172A), height: 1.45),
          ),
          if ((notes ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              notes!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.45),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: busy ? null : onEditAddress,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(hasAddress ? Icons.edit_location_alt_outlined : Icons.add_location_alt_outlined),
              label: Text(hasAddress ? 'Edit Address' : 'Add Address'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuyerCheckoutInfoCard extends StatelessWidget {
  const _BuyerCheckoutInfoCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: const Color(0xFF2563EB)),
              const SizedBox(width: 8),
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _BuyerHubData {
  const _BuyerHubData({
    required this.notice,
    required this.wishlistItems,
    required this.cartItems,
    required this.cartPricing,
  });

  final String? notice;
  final List<_BuyerWishlistItem> wishlistItems;
  final List<_BuyerCartItem> cartItems;
  final _BuyerCartPricingSnapshot cartPricing;
}

class _BuyerProductItem {
  const _BuyerProductItem({
    required this.id,
    required this.sellerId,
    required this.name,
    required this.description,
    required this.rawPrice,
    required this.formattedPrice,
    required this.stock,
    required this.imageUrl,
    required this.accent,
    required this.icon,
    required this.variantType,
    required this.variantValues,
  });

  final int id;
  final int sellerId;
  final String name;
  final String description;
  final double rawPrice;
  final String formattedPrice;
  final int stock;
  final String? imageUrl;
  final Color accent;
  final IconData icon;
  final String variantType;
  final List<String> variantValues;
}

class _BuyerWishlistItem {
  const _BuyerWishlistItem({
    required this.product,
    required this.createdAt,
  });

  final _BuyerProductItem product;
  final DateTime? createdAt;
}

class _BuyerCartItem {
  const _BuyerCartItem({
    required this.orderItemId,
    required this.product,
    required this.quantity,
    required this.variantType,
    required this.variantValue,
  });

  final int orderItemId;
  final _BuyerProductItem product;
  final int quantity;
  final String variantType;
  final String? variantValue;

  double get totalPrice => product.rawPrice * quantity;
}

class _BuyerCartPricingSnapshot {
  const _BuyerCartPricingSnapshot({
    required this.subtotal,
    required this.shippingFee,
    required this.taxAmount,
    required this.totalAmount,
    required this.freeShippingThreshold,
    required this.isShippingFree,
    required this.shippingBreakdown,
  });

  const _BuyerCartPricingSnapshot.empty()
      : subtotal = 0,
        shippingFee = 0,
        taxAmount = 0,
        totalAmount = 0,
        freeShippingThreshold = 2000,
        isShippingFree = true,
        shippingBreakdown = const <_BuyerSellerShippingEntry>[];

  final double subtotal;
  final double shippingFee;
  final double taxAmount;
  final double totalAmount;
  final double freeShippingThreshold;
  final bool isShippingFree;
  final List<_BuyerSellerShippingEntry> shippingBreakdown;
}

class _BuyerSellerShippingEntry {
  const _BuyerSellerShippingEntry({
    required this.sellerId,
    required this.storeName,
    required this.shippingFee,
    required this.subtotal,
    required this.reason,
  });

  final int sellerId;
  final String storeName;
  final double shippingFee;
  final double subtotal;
  final String reason;
}

class _BuyerHubStatChip extends StatelessWidget {
  const _BuyerHubStatChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _BuyerNoticeCard extends StatelessWidget {
  const _BuyerNoticeCard({required this.message});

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

class _BuyerHubSegmentButton extends StatelessWidget {
  const _BuyerHubSegmentButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.count,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: active ? Colors.white : const Color(0xFF475569)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '$label ($count)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? Colors.white : const Color(0xFF0F172A),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BuyerWishlistSection extends StatelessWidget {
  const _BuyerWishlistSection({
    required this.items,
    required this.busyProductIds,
    required this.onOpenProduct,
    required this.onRemove,
    required this.onMoveToCart,
  });

  final List<_BuyerWishlistItem> items;
  final Set<int> busyProductIds;
  final ValueChanged<_BuyerWishlistItem> onOpenProduct;
  final ValueChanged<_BuyerWishlistItem> onRemove;
  final ValueChanged<_BuyerWishlistItem> onMoveToCart;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const _BuyerEmptyState(
        icon: Icons.favorite_border_rounded,
        title: 'Your wishlist is empty',
        subtitle: 'Start saving products you love and move them into your cart whenever you are ready.',
      );
    }

    return Column(
      children: items
          .map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _BuyerWishlistCard(
                item: item,
                busy: busyProductIds.contains(item.product.id),
                onOpenProduct: () => onOpenProduct(item),
                onRemove: () => onRemove(item),
                onMoveToCart: () => onMoveToCart(item),
              ),
            ),
          )
          .toList(),
    );
  }
}

class _BuyerCartSection extends StatelessWidget {
  const _BuyerCartSection({
    required this.items,
    required this.cartPricing,
    required this.formatPrice,
    required this.freeShippingNote,
    required this.shippingAddress,
    required this.shippingNotes,
    required this.addressBusy,
    required this.busyCartItemIds,
    required this.checkoutBusy,
    required this.onOpenProduct,
    required this.onIncrease,
    required this.onDecrease,
    required this.onEditQuantity,
    required this.onEditAddress,
    required this.onCheckout,
    required this.onRemove,
  });

  final List<_BuyerCartItem> items;
  final _BuyerCartPricingSnapshot cartPricing;
  final String Function(double) formatPrice;
  final String freeShippingNote;
  final String? shippingAddress;
  final String? shippingNotes;
  final bool addressBusy;
  final Set<int> busyCartItemIds;
  final bool checkoutBusy;
  final ValueChanged<_BuyerCartItem> onOpenProduct;
  final ValueChanged<_BuyerCartItem> onIncrease;
  final ValueChanged<_BuyerCartItem> onDecrease;
  final ValueChanged<_BuyerCartItem> onEditQuantity;
  final Future<bool> Function() onEditAddress;
  final VoidCallback onCheckout;
  final ValueChanged<_BuyerCartItem> onRemove;

  @override
  Widget build(BuildContext context) {
    final content = items.isEmpty
        ? const <Widget>[
            _BuyerEmptyState(
              icon: Icons.shopping_cart_outlined,
              title: 'Your cart is empty',
              subtitle: 'Products you add to cart will appear here with a quick order summary for checkout.',
            ),
          ]
        : <Widget>[
            ...items.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _BuyerCartCard(
                  item: item,
                  busy: busyCartItemIds.contains(item.orderItemId),
                  onOpenProduct: () => onOpenProduct(item),
                  onIncrease: () => onIncrease(item),
                  onDecrease: () => onDecrease(item),
                  onEditQuantity: () => onEditQuantity(item),
                  onRemove: () => onRemove(item),
                ),
              ),
            ),
            _BuyerCartSummaryCard(
              itemCount: items.length,
              cartPricing: cartPricing,
              formatPrice: formatPrice,
              freeShippingNote: freeShippingNote,
              busy: checkoutBusy,
              onCheckout: onCheckout,
            ),
          ];

    return Column(
      children: [
        _BuyerCartAddressCard(
          address: shippingAddress,
          notes: shippingNotes,
          busy: addressBusy,
          onEditAddress: () => unawaited(onEditAddress()),
        ),
        const SizedBox(height: 14),
        ...content,
      ],
    );
  }
}

class _BuyerWishlistCard extends StatelessWidget {
  const _BuyerWishlistCard({
    required this.item,
    required this.busy,
    required this.onOpenProduct,
    required this.onRemove,
    required this.onMoveToCart,
  });

  final _BuyerWishlistItem item;
  final bool busy;
  final VoidCallback onOpenProduct;
  final VoidCallback onRemove;
  final VoidCallback onMoveToCart;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: onOpenProduct,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _BuyerProductThumb(product: item.product, size: 92),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Text(
                                  item.product.variantType == 'none' ? 'Saved Item' : 'Variant item',
                                  style: const TextStyle(
                                    color: Color(0xFF475569),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                item.product.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      height: 1.3,
                                    ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.product.formattedPrice,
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
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isCompact = constraints.maxWidth < 300;
                    final removeButton = OutlinedButton.icon(
                      onPressed: busy ? null : onRemove,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Remove'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        side: const BorderSide(color: Color(0xFF94A3B8)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        foregroundColor: const Color(0xFF334155),
                      ),
                    );
                    final moveButton = ElevatedButton.icon(
                      onPressed: busy ? null : onMoveToCart,
                      icon: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.shopping_cart_rounded, size: 18),
                      label: Text(item.product.variantType == 'none' ? 'Add to Cart' : 'Choose Variant'),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        elevation: 0,
                      ),
                    );

                    if (isCompact) {
                      return Column(
                        children: [
                          SizedBox(width: double.infinity, child: moveButton),
                          const SizedBox(height: 10),
                          SizedBox(width: double.infinity, child: removeButton),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(child: removeButton),
                        const SizedBox(width: 10),
                        Expanded(child: moveButton),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BuyerCartCard extends StatelessWidget {
  const _BuyerCartCard({
    required this.item,
    required this.busy,
    required this.onOpenProduct,
    required this.onIncrease,
    required this.onDecrease,
    required this.onEditQuantity,
    required this.onRemove,
  });

  final _BuyerCartItem item;
  final bool busy;
  final VoidCallback onOpenProduct;
  final VoidCallback onIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onEditQuantity;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: InkWell(
                  onTap: onOpenProduct,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _BuyerProductThumb(product: item.product, size: 92),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.product.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      height: 1.3,
                                    ),
                              ),
                              if (item.variantValue != null && item.variantValue!.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '${item.variantType == 'colors' ? 'Color' : 'Size'}: ${item.variantValue}',
                                    style: const TextStyle(
                                      color: Color(0xFF1D4ED8),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Text(
                                '${item.product.formattedPrice} each',
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF64748B),
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: busy ? null : onRemove,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Remove'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: busy ? null : onDecrease,
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    busy
                        ? const SizedBox(
                            width: 28,
                            height: 28,
                            child: Padding(
                              padding: EdgeInsets.all(4),
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : SizedBox(
                            width: 52,
                            child: TextButton(
                              onPressed: onEditQuantity,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(52, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: const Color(0xFF0F172A),
                              ),
                              child: Text(
                                '${item.quantity}',
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                    IconButton(
                      onPressed: busy || item.product.stock <= 0 ? null : onIncrease,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                '₱${item.totalPrice.toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                    ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BuyerCartSummaryCard extends StatelessWidget {
  const _BuyerCartSummaryCard({
    required this.itemCount,
    required this.cartPricing,
    required this.formatPrice,
    required this.freeShippingNote,
    required this.busy,
    required this.onCheckout,
  });

  final int itemCount;
  final _BuyerCartPricingSnapshot cartPricing;
  final String Function(double) formatPrice;
  final String freeShippingNote;
  final bool busy;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) {
    final shippingRows = cartPricing.shippingBreakdown.isNotEmpty
        ? cartPricing.shippingBreakdown
        : <_BuyerSellerShippingEntry>[
            _BuyerSellerShippingEntry(
              sellerId: 0,
              storeName: 'Shipping',
              shippingFee: cartPricing.shippingFee,
              subtotal: cartPricing.subtotal,
              reason: '',
            ),
          ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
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
            'Order Summary',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            '$itemCount active item${itemCount == 1 ? '' : 's'} in your cart',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF64748B),
                ),
          ),
          const SizedBox(height: 16),
          const _BuyerSummaryRow(label: 'Subtotal', value: null),
          _BuyerSummaryValue(value: formatPrice(cartPricing.subtotal)),
          for (final entry in shippingRows) ...[
            const SizedBox(height: 8),
            _BuyerSummaryRow(
              label: cartPricing.shippingBreakdown.isNotEmpty ? 'Shipping · ${entry.storeName}' : 'Shipping',
              value: entry.shippingFee == 0 ? 'Free' : formatPrice(entry.shippingFee),
            ),
          ],
          const SizedBox(height: 8),
          _BuyerSummaryRow(label: 'Convenience Fee', value: formatPrice(cartPricing.taxAmount)),
          const SizedBox(height: 8),
          const _BuyerSummaryRow(label: 'Payment', value: 'Cash on Delivery'),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 14),
          _BuyerSummaryRow(label: 'Estimated Total', value: formatPrice(cartPricing.totalAmount), emphasized: true),
          const SizedBox(height: 12),
          Text(
            freeShippingNote,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: const Color(0xFF64748B),
                  height: 1.45,
                ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: busy ? null : onCheckout,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.lock_outline_rounded),
              label: Text(busy ? 'Processing checkout...' : 'Checkout'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFF93C5FD),
                disabledForegroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuyerSummaryRow extends StatelessWidget {
  const _BuyerSummaryRow({required this.label, required this.value, this.emphasized = false});

  final String label;
  final String? value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: emphasized ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                  fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
                ),
          ),
        ),
        if (value != null)
          Text(
            value!,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF0F172A),
                  fontWeight: emphasized ? FontWeight.w800 : FontWeight.w700,
                ),
          ),
      ],
    );
  }
}

class _BuyerSummaryValue extends StatelessWidget {
  const _BuyerSummaryValue({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Text(
        value,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: const Color(0xFF0F172A),
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _BuyerProductThumb extends StatelessWidget {
  const _BuyerProductThumb({required this.product, required this.size});

  final _BuyerProductItem product;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            product.accent.withValues(alpha: 0.14),
            product.accent.withValues(alpha: 0.04),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(16),
        ),
        child: product.imageUrl == null
            ? Icon(product.icon, color: product.accent, size: 30)
            : ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.network(
                  product.imageUrl!,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Icon(product.icon, color: product.accent, size: 30),
                ),
              ),
      ),
    );
  }
}

class _BuyerEmptyState extends StatelessWidget {
  const _BuyerEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(26),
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
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(icon, color: const Color(0xFF2563EB), size: 32),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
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
