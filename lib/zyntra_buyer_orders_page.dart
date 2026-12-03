import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_product_detail_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraBuyerOrdersPage extends StatefulWidget {
  const ZyntraBuyerOrdersPage({super.key});

  @override
  State<ZyntraBuyerOrdersPage> createState() => _ZyntraBuyerOrdersPageState();
}

class _ZyntraBuyerOrdersPageState extends State<ZyntraBuyerOrdersPage> {
  _BuyerOrdersData? _data;
  bool _loading = true;
  String _sessionKey = '';
  int _orderRevision = -1;
  final Set<String> _confirmingReferences = <String>{};
  int _selectedStatusTab = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final nextKey = '${profile?.authUserId ?? 'guest'}:${profile?.role.id ?? 0}';
    final shouldReloadForSession = _sessionKey != nextKey || (_data == null && !_loading);
    final shouldReloadForOrders = _orderRevision != session.orderRevision;
    _sessionKey = nextKey;
    _orderRevision = session.orderRevision;
    if (!shouldReloadForSession && !shouldReloadForOrders && (_data != null || _loading)) {
      return;
    }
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

  Future<_BuyerOrdersData> _fetchData(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.buyer || (profile?.userId ?? 0) <= 0) {
      return const _BuyerOrdersData(
        notice: 'Order tracking is available once you sign in with a buyer account.',
        orders: <_BuyerTrackedOrder>[],
      );
    }

    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> orderRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> suborderRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> itemRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> productRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> attachmentRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> deliveryProofRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> reviewRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> sellerRows = const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> riderRows = const <Map<String, dynamic>>[];

    try {
      final rows = await client
          .from('orders')
          .select('order_id, reference, subtotal, shipping_fee, tax_amount, total_amount, cash_type, status, created_at, updated_at')
          .eq('user_id', profile!.userId)
          .order('created_at', ascending: false);
      orderRows = _mapRows(rows);
    } catch (_) {
      return const _BuyerOrdersData(
        notice: 'Track Orders is unavailable right now. Apply the latest buyer order SQL migration, then try again.',
        orders: <_BuyerTrackedOrder>[],
      );
    }

    final orderIds = orderRows.map((row) => _asInt(row['order_id'])).where((id) => id > 0).toList();
    final references = orderRows
        .map((row) => (row['reference'] ?? '').toString().trim())
        .where((value) => value.isNotEmpty)
        .toList();

    if (orderIds.isNotEmpty) {
      try {
        final rows = await client
            .from('order_suborders')
            .select('suborder_id, order_id, seller_id, reference, status, shipping_fee, updated_at, pickup_status, pickup_rider_id')
            .inFilter('order_id', orderIds)
            .order('suborder_id', ascending: true);
        suborderRows = _mapRows(rows);
      } catch (_) {
        notice = 'Some shipment groups are unavailable right now.';
      }
    }

    final suborderIds = suborderRows.map((row) => _asInt(row['suborder_id'])).where((id) => id > 0).toSet().toList();
    if (suborderIds.isNotEmpty) {
      try {
        final rows = await client
            .from('delivery_proofs')
            .select('proof_id, suborder_id, image_path, captured_at, created_at')
            .inFilter('suborder_id', suborderIds)
            .order('created_at', ascending: false)
            .order('proof_id', ascending: false);
        deliveryProofRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Delivery proof images are unavailable right now.';
      }
    }

    if (references.isNotEmpty) {
      try {
        final rows = await client
            .from('order_items')
            .select('order_items_id, suborder_id, product_id, quantity, variant_type, variant_value, reference, status')
            .eq('user_id', profile.userId)
            .inFilter('reference', references)
            .order('order_items_id', ascending: true);
        itemRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some order item details are unavailable right now.';
      }
    }

    final productIds = itemRows.map((row) => _asInt(row['product_id'])).where((id) => id > 0).toSet().toList();
    if (productIds.isNotEmpty) {
      try {
        final rows = await client
            .from('products')
            .select('product_id, product_name, price, qty, description, status')
            .inFilter('product_id', productIds);
        productRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some product details are unavailable right now.';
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

      try {
        final rows = await client
            .from('product_reviews')
            .select('review_id, product_id, order_items_id, user_id')
            .eq('user_id', profile.userId)
            .inFilter('product_id', productIds);
        reviewRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some review details are unavailable right now.';
      }
    }

    final sellerIds = suborderRows.map((row) => _asInt(row['seller_id'])).where((id) => id > 0).toSet().toList();
    if (sellerIds.isNotEmpty) {
      try {
        final rows = await client
            .from('seller_details')
            .select('user_id, store_name, status')
            .eq('status', 1)
            .inFilter('user_id', sellerIds);
        sellerRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Seller support details are unavailable right now.';
      }
    }

    final riderIds = suborderRows.map((row) => _asInt(row['pickup_rider_id'])).where((id) => id > 0).toSet().toList();
    if (riderIds.isNotEmpty) {
      try {
        final rows = await client
            .from('delivery_partners')
            .select('user_id, full_name, phone, vehicle_type, plate_number, status')
            .eq('status', 1)
            .inFilter('user_id', riderIds);
        riderRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Rider support details are unavailable right now.';
      }
    }

    final productsById = <int, Map<String, dynamic>>{
      for (final row in productRows) _asInt(row['product_id']): row,
    };
    final imagesByProductId = await _resolveImagesByProduct(attachmentRows);
    final reviewedProductIds = reviewRows.map((row) => _asInt(row['product_id'])).where((id) => id > 0).toSet();
    final sellerContactsByUserId = <int, _OrderSupportContact>{
      for (final row in sellerRows)
        _asInt(row['user_id']): _OrderSupportContact(
          role: _OrderSupportContactRole.seller,
          userId: _asInt(row['user_id']),
          displayName: ((row['store_name'] ?? '').toString().trim().isEmpty ? 'Seller' : (row['store_name'] ?? '').toString().trim()),
        ),
    };
    final riderContactsByUserId = <int, _OrderSupportContact>{
      for (final row in riderRows)
        _asInt(row['user_id']): _OrderSupportContact(
          role: _OrderSupportContactRole.rider,
          userId: _asInt(row['user_id']),
          displayName: ((row['full_name'] ?? '').toString().trim().isEmpty ? 'Assigned rider' : (row['full_name'] ?? '').toString().trim()),
          phone: (row['phone'] ?? '').toString().trim(),
          vehicleType: (row['vehicle_type'] ?? '').toString().trim(),
          plateNumber: (row['plate_number'] ?? '').toString().trim(),
        ),
    };
    final proofsBySuborderId = await _resolveLatestDeliveryProofs(deliveryProofRows);

    final itemsBySuborder = <int, List<_BuyerTrackedItem>>{};
    for (final row in itemRows) {
      final suborderId = _asInt(row['suborder_id']);
      final productId = _asInt(row['product_id']);
      final product = productsById[productId];
      final name = (product?['product_name'] ?? 'Unnamed product').toString().trim();
      final quantity = _asInt(row['quantity']).clamp(0, 9999);
      final unitPrice = _asDouble(product?['price']);
      final item = _BuyerTrackedItem(
        orderItemId: _asInt(row['order_items_id']),
        productId: productId,
        productName: name.isEmpty ? 'Unnamed product' : name,
        imageUrl: imagesByProductId[productId],
        quantity: quantity,
        unitPrice: unitPrice,
        totalPrice: unitPrice * quantity,
        status: _asInt(row['status']),
        hasReview: reviewedProductIds.contains(productId),
        variantType: _normalizeVariantType((row['variant_type'] ?? 'none').toString()),
        variantValue: (row['variant_value'] ?? '').toString().trim(),
      );
      itemsBySuborder.putIfAbsent(suborderId, () => <_BuyerTrackedItem>[]).add(item);
    }

    final subordersByOrder = <int, List<_BuyerTrackedSuborder>>{};
    for (final row in suborderRows) {
      final orderId = _asInt(row['order_id']);
      final suborderId = _asInt(row['suborder_id']);
      final sellerId = _asInt(row['seller_id']);
      final pickupRiderId = _asInt(row['pickup_rider_id']);
      final items = itemsBySuborder[suborderId] ?? const <_BuyerTrackedItem>[];
      final proof = proofsBySuborderId[suborderId];
      subordersByOrder.putIfAbsent(orderId, () => <_BuyerTrackedSuborder>[]).add(
            _BuyerTrackedSuborder(
              suborderId: suborderId,
              sellerId: sellerId,
              reference: (row['reference'] ?? '—').toString(),
              status: _asInt(row['status']),
              shippingFee: _asDouble(row['shipping_fee']),
              pickupStatus: _asInt(row['pickup_status']),
              pickupRiderId: pickupRiderId,
              updatedAt: _asDateTime(row['updated_at']),
              sellerDisplayName: sellerContactsByUserId[sellerId]?.displayName ?? 'Seller',
              riderDisplayName: riderContactsByUserId[pickupRiderId]?.displayName,
              deliveryProofImageUrl: proof?.imageUrl,
              deliveryProofCapturedAt: proof?.capturedAt,
              items: items,
            ),
          );
    }

    final orders = orderRows.map((row) {
      final orderId = _asInt(row['order_id']);
      final suborders = subordersByOrder[orderId] ?? const <_BuyerTrackedSuborder>[];
      final suborderStatus = suborders.isEmpty
          ? 0
          : suborders.map((suborder) => suborder.status).reduce((left, right) => left > right ? left : right);
      final orderStatus = _asInt(row['status']);
      final mergedStatus = orderStatus > suborderStatus ? orderStatus : suborderStatus;
      final createdAt = _asDateTime(row['created_at']);
      final updatedAt = _asDateTime(row['updated_at']);
      final allItems = suborders.expand((suborder) => suborder.items).toList();
      final primarySellerId = suborders.fold<int>(0, (current, suborder) => current > 0 ? current : suborder.sellerId);
      final sellerChat = primarySellerId <= 0
          ? null
          : sellerContactsByUserId[primarySellerId] ??
              _OrderSupportContact(
                role: _OrderSupportContactRole.seller,
                userId: primarySellerId,
                displayName: 'Seller',
              );
      _OrderSupportContact? riderChat;
      for (final suborder in suborders) {
        if (suborder.pickupRiderId <= 0 || suborder.status < 2 || suborder.status > 4) {
          continue;
        }
        riderChat = riderContactsByUserId[suborder.pickupRiderId] ??
            _OrderSupportContact(
              role: _OrderSupportContactRole.rider,
              userId: suborder.pickupRiderId,
              displayName: 'Assigned rider',
            );
        break;
      }
      return _BuyerTrackedOrder(
        orderId: orderId,
        reference: (row['reference'] ?? '').toString().trim(),
        subtotal: _asDouble(row['subtotal']),
        shippingFee: _asDouble(row['shipping_fee']),
        taxAmount: _asDouble(row['tax_amount']),
        totalAmount: _asDouble(row['total_amount']),
        paymentMethod: _formatPaymentMethod((row['cash_type'] ?? 'cod').toString()),
        status: mergedStatus <= 0 ? 1 : mergedStatus,
        createdAt: createdAt,
        updatedAt: updatedAt,
        estimatedDelivery: createdAt?.add(const Duration(days: 5)),
        shippingAddress: profile.addressProfile?.formattedAddress,
        suborders: suborders,
        itemCount: allItems.fold<int>(0, (sum, item) => sum + item.quantity),
        sellerChat: sellerChat,
        riderChat: riderChat,
      );
    }).toList();

    return _BuyerOrdersData(notice: notice, orders: orders);
  }

  Future<bool> _promptConfirmOrder(String reference) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm order'),
        content: Text(
          'Confirm that order #$reference was delivered correctly? Delivered items in this order will be marked as completed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirm Order'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      return false;
    }
    return _confirmOrder(reference);
  }

  Future<bool> _confirmOrder(String reference) async {
    if (reference.trim().isEmpty || _confirmingReferences.contains(reference)) {
      return false;
    }

    final session = ZyntraSessionScope.read(context);
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (mounted) {
      setState(() {
        _confirmingReferences.add(reference);
      });
    }

    try {
      await Supabase.instance.client.rpc('buyer_confirm_order', params: {'p_reference': reference});
      if (!mounted) {
        return true;
      }

      session.notifyOrdersChanged();
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Order #$reference marked as completed.')),
        );
      }
      return true;
    } on PostgrestException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to confirm this order right now.' : error.message)),
        );
      }
      return false;
    } catch (_) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to confirm this order right now.')),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _confirmingReferences.remove(reference);
        });
      }
    }
  }

  Future<void> _openOrderDetail(_BuyerTrackedOrder order) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _BuyerOrderDetailPage(
          order: order,
          onConfirmOrder: _promptConfirmOrder,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    await _loadData(profile: ZyntraSessionScope.read(context).profile);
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
    return imageByProductId;
  }

  Future<Map<int, _BuyerDeliveryProof>> _resolveLatestDeliveryProofs(List<Map<String, dynamic>> proofRows) async {
    final proofsBySuborderId = <int, _BuyerDeliveryProof>{};
    for (final row in proofRows) {
      final suborderId = _asInt(row['suborder_id']);
      if (suborderId <= 0 || proofsBySuborderId.containsKey(suborderId)) {
        continue;
      }
      final imageUrl = await ZyntraMediaResolver.resolveDeliveryProofForDisplay(row['image_path']);
      if (imageUrl == null || imageUrl.isEmpty) {
        continue;
      }
      proofsBySuborderId[suborderId] = _BuyerDeliveryProof(
        imageUrl: imageUrl,
        capturedAt: _asDateTime(row['captured_at'] ?? row['created_at']),
      );
    }
    return proofsBySuborderId;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final orders = data?.orders ?? const <_BuyerTrackedOrder>[];
    final inTransitCount = orders.where((order) => order.status == 2 || order.status == 3).length;
    final completedCount = orders.where((order) => order.status == 4 || order.status == 6).length;
    final tabs = _trackingTabs(orders);
    final selectedTab = tabs.firstWhere(
      (tab) => tab.status == _selectedStatusTab,
      orElse: () => tabs.first,
    );
    final filteredOrders = orders.where((order) => order.status == selectedTab.status).toList();

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _loadData(profile: ZyntraSessionScope.read(context).profile),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0F172A), Color(0xFF1D4ED8), Color(0xFF60A5FA)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: const [BoxShadow(color: Color(0x220F172A), blurRadius: 24, offset: Offset(0, 12))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.local_shipping_rounded, color: Colors.white),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Track Orders',
                            style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'View your live order progress, review shipment groups, and open each order for detailed tracking.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Colors.white.withValues(alpha: 0.88),
                            height: 1.45,
                          ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _MetricChip(label: 'Orders', value: '${orders.length}'),
                        _MetricChip(label: 'In Transit', value: '$inTransitCount'),
                        _MetricChip(label: 'Completed', value: '$completedCount'),
                      ],
                    ),
                  ],
                ),
              ),
              if (data?.notice case final notice?) ...[
                const SizedBox(height: 14),
                _NoticeCard(message: notice),
              ],
              const SizedBox(height: 18),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: tabs
                      .map(
                        (tab) => Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: _TrackingStatusTabChip(
                            label: tab.label,
                            count: tab.count,
                            selected: tab.status == selectedTab.status,
                            onTap: () {
                              if (_selectedStatusTab == tab.status) {
                                return;
                              }
                              setState(() {
                                _selectedStatusTab = tab.status;
                              });
                            },
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              const SizedBox(height: 18),
              if (_loading && data == null)
                const Padding(
                  padding: EdgeInsets.only(top: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (orders.isEmpty)
                const _EmptyCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'No orders yet',
                  subtitle: 'Checked out orders will appear here with live shipment progress and status updates.',
                )
              else if (filteredOrders.isEmpty)
                _EmptyCard(
                  icon: _emptyIconForStatus(selectedTab.status),
                  title: _emptyTitleForStatus(selectedTab.status),
                  subtitle: _emptySubtitleForStatus(selectedTab.status),
                )
              else
                ...filteredOrders.map(
                  (order) => Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _OrderCard(
                      order: order,
                      isConfirming: _confirmingReferences.contains(order.reference),
                      onConfirmOrder: order.hasDeliveredItems ? () => _promptConfirmOrder(order.reference) : null,
                      onOpen: () => unawaited(_openOrderDetail(order)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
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
    return 1;
  }

  List<_TrackingStatusTab> _trackingTabs(List<_BuyerTrackedOrder> orders) {
    const statuses = <int>[1, 7, 2, 3, 4, 6, 5, 8];
    return statuses
        .map(
          (status) => _TrackingStatusTab(
            status: status,
            label: _statusText(status),
            count: orders.where((order) => order.status == status).length,
          ),
        )
        .toList();
  }
}

class _BuyerDeliveryProof {
  const _BuyerDeliveryProof({required this.imageUrl, required this.capturedAt});

  final String imageUrl;
  final DateTime? capturedAt;
}

class _BuyerOrdersData {
  const _BuyerOrdersData({required this.notice, required this.orders});

  final String? notice;
  final List<_BuyerTrackedOrder> orders;
}

enum _OrderSupportContactRole { seller, rider }

class _OrderSupportContact {
  const _OrderSupportContact({
    required this.role,
    required this.userId,
    required this.displayName,
    this.phone,
    this.vehicleType,
    this.plateNumber,
  });

  final _OrderSupportContactRole role;
  final int userId;
  final String displayName;
  final String? phone;
  final String? vehicleType;
  final String? plateNumber;

  bool get isRider => role == _OrderSupportContactRole.rider;

  String get roleLabel => isRider ? 'Rider' : 'Seller';

  String get chatTitle => isRider ? 'Chat with your rider' : 'Chat with $displayName';

  String? get detailLine {
    if (!isRider) {
      return null;
    }
    final details = <String>[
      if ((vehicleType ?? '').trim().isNotEmpty) vehicleType!.trim(),
      if ((plateNumber ?? '').trim().isNotEmpty) plateNumber!.trim(),
      if ((phone ?? '').trim().isNotEmpty) phone!.trim(),
    ];
    if (details.isEmpty) {
      return null;
    }
    return details.join(' · ');
  }
}

class _BuyerTrackedOrder {
  const _BuyerTrackedOrder({
    required this.orderId,
    required this.reference,
    required this.subtotal,
    required this.shippingFee,
    required this.taxAmount,
    required this.totalAmount,
    required this.paymentMethod,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.estimatedDelivery,
    required this.shippingAddress,
    required this.suborders,
    required this.itemCount,
    required this.sellerChat,
    required this.riderChat,
  });

  final int orderId;
  final String reference;
  final double subtotal;
  final double shippingFee;
  final double taxAmount;
  final double totalAmount;
  final String paymentMethod;
  final int status;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? estimatedDelivery;
  final String? shippingAddress;
  final List<_BuyerTrackedSuborder> suborders;
  final int itemCount;
  final _OrderSupportContact? sellerChat;
  final _OrderSupportContact? riderChat;

  List<_BuyerTrackedItem> get items => suborders.expand((suborder) => suborder.items).toList();
  List<_BuyerTrackedSuborder> get proofSuborders => suborders
      .where(
        (suborder) => (suborder.status == 4 || suborder.status == 6) &&
            (suborder.deliveryProofImageUrl?.isNotEmpty ?? false),
      )
      .toList(growable: false);
  bool get hasDeliveredItems => items.any((item) => item.status == 4);
  bool get hasReviewableItems => items.any((item) => item.canReview);

  _BuyerTrackedOrder copyWith({int? status, List<_BuyerTrackedSuborder>? suborders}) {
    final nextSuborders = suborders ?? this.suborders;
    return _BuyerTrackedOrder(
      orderId: orderId,
      reference: reference,
      subtotal: subtotal,
      shippingFee: shippingFee,
      taxAmount: taxAmount,
      totalAmount: totalAmount,
      paymentMethod: paymentMethod,
      status: status ?? _deriveOrderStatus(nextSuborders, this.status),
      createdAt: createdAt,
      updatedAt: updatedAt,
      estimatedDelivery: estimatedDelivery,
      shippingAddress: shippingAddress,
      suborders: nextSuborders,
      itemCount: itemCount,
      sellerChat: sellerChat,
      riderChat: riderChat,
    );
  }

  _BuyerTrackedOrder confirmDeliveredItems() {
    final nextSuborders = suborders.map((suborder) => suborder.confirmDeliveredItems()).toList();
    return copyWith(suborders: nextSuborders, status: _deriveOrderStatus(nextSuborders, status));
  }

  _BuyerTrackedOrder markReviewedProduct(int productId) {
    final nextSuborders = suborders.map((suborder) => suborder.markReviewedProduct(productId)).toList();
    return copyWith(suborders: nextSuborders);
  }
}

class _BuyerTrackedSuborder {
  const _BuyerTrackedSuborder({
    required this.suborderId,
    required this.sellerId,
    required this.reference,
    required this.status,
    required this.shippingFee,
    required this.pickupStatus,
    required this.pickupRiderId,
    required this.updatedAt,
    required this.sellerDisplayName,
    required this.riderDisplayName,
    required this.deliveryProofImageUrl,
    required this.deliveryProofCapturedAt,
    required this.items,
  });

  final int suborderId;
  final int sellerId;
  final String reference;
  final int status;
  final double shippingFee;
  final int pickupStatus;
  final int pickupRiderId;
  final DateTime? updatedAt;
  final String sellerDisplayName;
  final String? riderDisplayName;
  final String? deliveryProofImageUrl;
  final DateTime? deliveryProofCapturedAt;
  final List<_BuyerTrackedItem> items;

  _BuyerTrackedSuborder copyWith({int? status, List<_BuyerTrackedItem>? items}) {
    final nextItems = items ?? this.items;
    return _BuyerTrackedSuborder(
      suborderId: suborderId,
      sellerId: sellerId,
      reference: reference,
      status: status ?? _deriveSuborderStatus(nextItems, this.status),
      shippingFee: shippingFee,
      pickupStatus: pickupStatus,
      pickupRiderId: pickupRiderId,
      updatedAt: updatedAt,
      sellerDisplayName: sellerDisplayName,
      riderDisplayName: riderDisplayName,
      deliveryProofImageUrl: deliveryProofImageUrl,
      deliveryProofCapturedAt: deliveryProofCapturedAt,
      items: nextItems,
    );
  }

  _BuyerTrackedSuborder confirmDeliveredItems() {
    final nextItems = items.map((item) => item.status == 4 ? item.copyWith(status: 6) : item).toList();
    return copyWith(items: nextItems, status: _deriveSuborderStatus(nextItems, status));
  }

  _BuyerTrackedSuborder markReviewedProduct(int productId) {
    final nextItems = items
        .map((item) => item.productId == productId ? item.copyWith(hasReview: true) : item)
        .toList();
    return copyWith(items: nextItems);
  }
}

class _BuyerTrackedItem {
  const _BuyerTrackedItem({
    required this.orderItemId,
    required this.productId,
    required this.productName,
    required this.imageUrl,
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
    required this.status,
    required this.hasReview,
    required this.variantType,
    required this.variantValue,
  });

  final int orderItemId;
  final int productId;
  final String productName;
  final String? imageUrl;
  final int quantity;
  final double unitPrice;
  final double totalPrice;
  final int status;
  final bool hasReview;
  final String variantType;
  final String variantValue;

  bool get canReview => status == 6 && productId > 0 && orderItemId > 0 && !hasReview;

  _BuyerTrackedItem copyWith({int? status, bool? hasReview}) {
    return _BuyerTrackedItem(
      orderItemId: orderItemId,
      productId: productId,
      productName: productName,
      imageUrl: imageUrl,
      quantity: quantity,
      unitPrice: unitPrice,
      totalPrice: totalPrice,
      status: status ?? this.status,
      hasReview: hasReview ?? this.hasReview,
      variantType: variantType,
      variantValue: variantValue,
    );
  }
}

class _TrackingStatusTab {
  const _TrackingStatusTab({
    required this.status,
    required this.label,
    required this.count,
  });

  final int status;
  final String label;
  final int count;
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.onOpen,
    this.onConfirmOrder,
    this.isConfirming = false,
  });

  final _BuyerTrackedOrder order;
  final VoidCallback onOpen;
  final VoidCallback? onConfirmOrder;
  final bool isConfirming;

  @override
  Widget build(BuildContext context) {
    final firstItem = order.items.isEmpty ? null : order.items.first;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Order #${order.reference}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      '${_formatDate(order.createdAt)} · ETA ${_formatDate(order.estimatedDelivery)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              _StatusPill(status: order.status),
            ],
          ),
          if (firstItem != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                _OrderThumb(imageUrl: firstItem.imageUrl),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(firstItem.productName, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text('${order.itemCount} item${order.itemCount == 1 ? '' : 's'} in this order', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    ],
                  ),
                ),
                Text(_money(order.totalAmount), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: const Color(0xFF1D4ED8))),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (onConfirmOrder != null) ...[
            Text(
              'This order was delivered and is waiting for your confirmation.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              if (onConfirmOrder != null) ...[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: isConfirming ? null : onConfirmOrder,
                    icon: isConfirming
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.verified_rounded),
                    label: Text(isConfirming ? 'Confirming...' : 'Confirm Order'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('View Tracking'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BuyerOrderDetailPage extends StatefulWidget {
  const _BuyerOrderDetailPage({
    required this.order,
    required this.onConfirmOrder,
  });

  final _BuyerTrackedOrder order;
  final Future<bool> Function(String reference) onConfirmOrder;

  @override
  State<_BuyerOrderDetailPage> createState() => _BuyerOrderDetailPageState();

}

class _BuyerOrderDetailPageState extends State<_BuyerOrderDetailPage> {
  late _BuyerTrackedOrder _order;
  bool _confirming = false;
  final Set<int> _reviewingItemIds = <int>{};

  @override
  void initState() {
    super.initState();
    _order = widget.order;
  }

  Future<void> _handleConfirmOrder() async {
    if (_confirming || !_order.hasDeliveredItems) {
      return;
    }
    setState(() {
      _confirming = true;
    });
    final success = await widget.onConfirmOrder(_order.reference);
    if (!mounted) {
      return;
    }
    setState(() {
      _confirming = false;
      if (success) {
        _order = _order.confirmDeliveredItems();
      }
    });
  }

  Future<void> _handleWriteReview(_BuyerTrackedItem item) async {
    if (_reviewingItemIds.contains(item.orderItemId) || !item.canReview) {
      return;
    }

    final draft = await showDialog<_ReviewDraft>(
      context: context,
      builder: (_) => _BuyerReviewDialog(productName: item.productName),
    );

    if (draft == null) {
      return;
    }

    if (!mounted) {
      return;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    late final SnackBar notification;

    setState(() {
      _reviewingItemIds.add(item.orderItemId);
    });

    var success = false;
    try {
      await Supabase.instance.client.rpc(
        'buyer_submit_product_review',
        params: {
          'p_product_id': item.productId,
          'p_rating': draft.rating,
          'p_comment': draft.comment,
          'p_order_item_id': item.orderItemId,
        },
      );
      success = true;
      notification = SnackBar(content: Text('Thanks! Your review for ${item.productName} was submitted.'));
    } on PostgrestException catch (error) {
      notification = SnackBar(content: Text(error.message.isEmpty ? 'Unable to submit your review right now.' : error.message));
    } catch (_) {
      notification = const SnackBar(content: Text('Unable to submit your review right now.'));
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _reviewingItemIds.remove(item.orderItemId);
      if (success) {
        _order = _order.markReviewedProduct(item.productId);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || messenger == null || !messenger.mounted) {
        return;
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(notification);
    });
  }

  Future<void> _openSupportChat(_OrderSupportContact contact) async {
    final profile = ZyntraSessionScope.read(context).profile;
    final buyerUserId = profile?.userId ?? 0;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (profile?.role != ZyntraUserRole.buyer || buyerUserId <= 0) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Sign in with a buyer account to use order support chat.')),
        );
      }
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _OrderConversationPage(
          orderId: _order.orderId,
          orderReference: _order.reference,
          buyerUserId: buyerUserId,
          contact: contact,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentStage = _timelineStage(_order.status);
    final itemCards = _order.suborders
        .expand(
          (suborder) => suborder.items.map(
            (item) => _TrackedItemCard(
              order: _order,
              suborder: suborder,
              item: item,
              onWriteReview: item.canReview ? () => _handleWriteReview(item) : null,
              isSubmittingReview: _reviewingItemIds.contains(item.orderItemId),
            ),
          ),
        )
        .toList();
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(title: Text('Order #${_order.reference}')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          children: [
            _SectionCard(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Order #${_order.reference}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text('Ordered on ${_formatDate(_order.createdAt)} · ETA ${_formatDate(_order.estimatedDelivery)}', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
                      ],
                    ),
                  ),
                  _StatusPill(status: _order.status),
                ],
              ),
            ),
            if (_order.hasDeliveredItems) ...[
              const SizedBox(height: 14),
              _SectionCard(
                title: 'Awaiting your confirmation',
                subtitle: 'Delivered items',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your rider marked this order as delivered. Confirm it to move delivered items into Completed and unlock reviews.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF475569), height: 1.45),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _confirming ? null : _handleConfirmOrder,
                        icon: _confirming
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.verified_rounded),
                        label: Text(_confirming ? 'Confirming...' : 'Confirm Order'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            _SectionCard(
              title: 'Item Status',
              subtitle: 'Products in this order',
              child: itemCards.isEmpty
                  ? Text(
                      'No products found for this order.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
                    )
                  : Column(
                      children: itemCards
                          .expand((card) => <Widget>[card, const SizedBox(height: 12)])
                          .toList()
                        ..removeLast(),
                    ),
            ),
            if (_order.proofSuborders.isNotEmpty) ...[
              const SizedBox(height: 14),
              _SectionCard(
                title: 'Delivery Proof',
                subtitle: 'Rider confirmation',
                child: Column(
                  children: _order.proofSuborders
                      .expand((suborder) => <Widget>[
                            _BuyerDeliveryProofCard(suborder: suborder),
                            const SizedBox(height: 12),
                          ])
                      .toList()
                    ..removeLast(),
                ),
              ),
            ],
            if (_order.sellerChat != null || (_order.riderChat != null && _order.status != 5)) ...[
              const SizedBox(height: 14),
              _SectionCard(
                title: 'Need Help?',
                subtitle: 'Order support',
                child: Column(
                  children: [
                    if (_order.sellerChat case final seller?)
                      _SupportContactTile(
                        contact: seller,
                        description: 'Chat directly with the seller about this order.',
                        onPressed: () => _openSupportChat(seller),
                      ),
                    if (_order.sellerChat != null && _order.riderChat != null && _order.status != 5)
                      const SizedBox(height: 12),
                    if (_order.riderChat != null && _order.status != 5)
                      _SupportContactTile(
                        contact: _order.riderChat!,
                        description: 'Reach your rider for pickup and delivery updates.',
                        onPressed: () => _openSupportChat(_order.riderChat!),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            _SectionCard(
              title: 'Order Timeline',
              subtitle: 'Tracking progress',
              child: _Timeline(stage: currentStage),
            ),
            const SizedBox(height: 14),
            _SectionCard(
              title: 'Order Summary',
              subtitle: 'Payment and totals',
              child: Column(
                children: [
                  _DetailRow(label: 'Items', value: '${_order.itemCount}'),
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Subtotal', value: _money(_order.subtotal)),
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Shipping Fee', value: _order.shippingFee == 0 ? 'Free' : _money(_order.shippingFee)),
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Convenience Fee', value: _money(_order.taxAmount)),
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Payment Method', value: _order.paymentMethod),
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  _DetailRow(label: 'Total', value: _money(_order.totalAmount), emphasized: true),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _SectionCard(
              title: 'Shipping To',
              subtitle: 'Delivery destination',
              child: Text(_order.shippingAddress ?? 'Address not available', style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45)),
            ),
            const SizedBox(height: 14),
            _SectionCard(
              title: 'Status Overview',
              subtitle: 'Shipment groups',
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _order.suborders.map((suborder) => _OverviewChip(label: '${suborder.reference} · ${_statusText(suborder.status)}')).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackedItemCard extends StatelessWidget {
  const _TrackedItemCard({
    required this.order,
    required this.suborder,
    required this.item,
    this.onWriteReview,
    this.isSubmittingReview = false,
  });

  final _BuyerTrackedOrder order;
  final _BuyerTrackedSuborder suborder;
  final _BuyerTrackedItem item;
  final VoidCallback? onWriteReview;
  final bool isSubmittingReview;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: item.productId <= 0
          ? null
          : () {
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => ZyntraProductDetailPage(
                    productId: item.productId,
                    productName: item.productName,
                    priceLabel: _money(item.unitPrice),
                    imageUrl: item.imageUrl,
                    icon: Icons.inventory_2_rounded,
                    color: const Color(0xFF2563EB),
                    initiallyWishlisted: false,
                  ),
                ),
              );
            },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          color: const Color(0xFFFAFCFF),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _OrderThumb(imageUrl: item.imageUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.productName, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text('Sub-ref ${suborder.reference}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                          ],
                        ),
                      ),
                      _StatusPill(status: item.status),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text('Qty ${item.quantity}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF475569))),
                      Text(_money(item.totalPrice), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF475569))),
                      Text('ETA ${_formatDate(order.estimatedDelivery)}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF475569))),
                    ],
                  ),
                  if (item.hasReview) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.rate_review_rounded, size: 16, color: Color(0xFF047857)),
                          const SizedBox(width: 8),
                          Text(
                            'Review submitted',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF047857), fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ] else if (item.canReview) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: isSubmittingReview ? null : onWriteReview,
                        icon: isSubmittingReview
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.rate_review_rounded),
                        label: Text(isSubmittingReview ? 'Submitting Review...' : 'Write Review'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF16A34A),
                          side: const BorderSide(color: Color(0xFF86EFAC)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BuyerDeliveryProofCard extends StatelessWidget {
  const _BuyerDeliveryProofCard({required this.suborder});

  final _BuyerTrackedSuborder suborder;

  @override
  Widget build(BuildContext context) {
    final imageUrl = suborder.deliveryProofImageUrl;
    if (imageUrl == null || imageUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        color: const Color(0xFFFAFCFF),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Image.network(
              imageUrl,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => Container(
                color: const Color(0xFFEFF6FF),
                alignment: Alignment.center,
                child: const Icon(Icons.broken_image_outlined, color: Color(0xFF2563EB), size: 34),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Sub-order ${suborder.reference}', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text(
                            suborder.status == 6 ? 'Completed' : 'Delivered',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    _StatusPill(status: suborder.status),
                  ],
                ),
                const SizedBox(height: 12),
                _DetailRow(label: 'Seller', value: suborder.sellerDisplayName),
                if ((suborder.riderDisplayName ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Rider', value: suborder.riderDisplayName!),
                ],
                if (suborder.deliveryProofCapturedAt != null) ...[
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Captured', value: _formatDate(suborder.deliveryProofCapturedAt)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewDraft {
  const _ReviewDraft({required this.rating, required this.comment});

  final int rating;
  final String comment;
}

class _BuyerReviewDialog extends StatefulWidget {
  const _BuyerReviewDialog({required this.productName});

  final String productName;

  @override
  State<_BuyerReviewDialog> createState() => _BuyerReviewDialogState();
}

class _BuyerReviewDialogState extends State<_BuyerReviewDialog> {
  final TextEditingController _commentController = TextEditingController();
  int _rating = 5;
  String? _errorText;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  void _submit() {
    FocusScope.of(context).unfocus();
    final comment = _commentController.text.trim();
    if (comment.isEmpty) {
      setState(() {
        _errorText = 'Please enter a review comment.';
      });
      return;
    }
    Navigator.of(context).pop(_ReviewDraft(rating: _rating, comment: comment));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Write Review'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.productName, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Your rating', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: List.generate(
                5,
                (index) => IconButton(
                  onPressed: () {
                    setState(() {
                      _rating = index + 1;
                    });
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF8FAFC),
                    foregroundColor: const Color(0xFFF59E0B),
                  ),
                  icon: Icon(
                    index < _rating ? Icons.star_rounded : Icons.star_border_rounded,
                    color: const Color(0xFFF59E0B),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _commentController,
              minLines: 3,
              maxLines: 5,
              decoration: InputDecoration(
                labelText: 'Your review',
                hintText: 'Share what you liked about this item.',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_errorText == null) {
                  return;
                }
                setState(() {
                  _errorText = null;
                });
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Submit Review'),
        ),
      ],
    );
  }
}

class _OrderConversationPage extends StatefulWidget {
  const _OrderConversationPage({
    required this.orderId,
    required this.orderReference,
    required this.buyerUserId,
    required this.contact,
  });

  final int orderId;
  final String orderReference;
  final int buyerUserId;
  final _OrderSupportContact contact;

  @override
  State<_OrderConversationPage> createState() => _OrderConversationPageState();
}

class _OrderConversationPageState extends State<_OrderConversationPage> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;

  int? _conversationId;
  List<_OrderConversationMessage> _messages = const <_OrderConversationMessage>[];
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
    final rows = _toMapList(
      await client
          .from('conversations')
          .select('conversation_id, buyer_id, seller_id, order_id')
          .eq('buyer_id', widget.buyerUserId)
          .eq('seller_id', widget.contact.userId)
          .order('conversation_id', ascending: true)
          .limit(1),
    );

    if (rows.isNotEmpty) {
      return _topLevelAsInt(rows.first['conversation_id']);
    }

    try {
      final inserted = Map<String, dynamic>.from(
        await client
            .from('conversations')
            .insert({
              'buyer_id': widget.buyerUserId,
              'seller_id': widget.contact.userId,
              'order_id': widget.orderId,
            })
            .select('conversation_id')
            .single(),
      );
      return _topLevelAsInt(inserted['conversation_id']);
    } on PostgrestException catch (error) {
      if ((error.code ?? '').trim() != '23505') {
        rethrow;
      }

      final existingRows = _toMapList(
        await client
            .from('conversations')
            .select('conversation_id, buyer_id, seller_id, order_id')
            .eq('buyer_id', widget.buyerUserId)
            .eq('seller_id', widget.contact.userId)
            .order('conversation_id', ascending: true)
            .limit(1),
      );
      if (existingRows.isNotEmpty) {
        return _topLevelAsInt(existingRows.first['conversation_id']);
      }
      rethrow;
    }
  }

  Future<List<_OrderConversationMessage>> _fetchMessages(int conversationId) async {
    final rows = _toMapList(
      await Supabase.instance.client
          .from('conversation_messages')
          .select('message_id, conversation_id, sender_id, message_text, is_read, read_at, created_at')
          .eq('conversation_id', conversationId)
          .order('message_id', ascending: true),
    );
    return rows.map(_OrderConversationMessage.fromMap).toList();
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

      final hadMessages = _messages.length;
      setState(() {
        _messages = messages;
        if (!silent) {
          _errorText = null;
        }
      });

      if (messages.length != hadMessages) {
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

  void _showChatNotice(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !messenger.mounted) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (_sending) {
      return;
    }

    if (text.isEmpty) {
      _showChatNotice('Type a message before sending.');
      return;
    }

    var conversationId = _conversationId;
    if (conversationId == null) {
      try {
        conversationId = await _ensureConversation();
        if (!mounted) {
          return;
        }
        setState(() {
          _conversationId = conversationId;
          _errorText = null;
        });
      } on PostgrestException catch (error) {
        if (!mounted) {
          return;
        }
        final message = error.message.isEmpty ? 'Unable to open this conversation right now.' : error.message;
        setState(() {
          _errorText = message;
        });
        _showChatNotice(message);
        return;
      } catch (_) {
        if (!mounted) {
          return;
        }
        const message = 'Unable to open this conversation right now.';
        setState(() {
          _errorText = message;
        });
        _showChatNotice(message);
        return;
      }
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
        _messages = <_OrderConversationMessage>[
          ..._messages,
          _OrderConversationMessage.fromMap(inserted),
        ];
        _sending = false;
      });
      _scheduleScrollToBottom(animated: true);
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      final message = error.message.isEmpty ? 'Unable to send your message right now.' : error.message;
      setState(() {
        _sending = false;
        _errorText = message;
      });
      _showChatNotice(message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      _messageController.text = text;
      setState(() {
        _sending = false;
        _errorText = 'Unable to send your message right now.';
      });
      _showChatNotice('Unable to send your message right now.');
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
        return;
      }
      _scrollController.jumpTo(offset);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FC),
      appBar: AppBar(title: Text(widget.contact.chatTitle)),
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
                    Text(widget.contact.displayName, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('Order #${widget.orderReference}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    if (widget.contact.detailLine case final detail?) ...[
                      const SizedBox(height: 6),
                      Text(detail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF475569))),
                    ],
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
                            child: _NoticeCard(message: error),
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
                                    child: _EmptyCard(
                                      icon: Icons.chat_bubble_outline_rounded,
                                      title: 'No messages yet',
                                      subtitle: 'Start the conversation about this order.',
                                    ),
                                  );
                                }
                                final message = _messages[index];
                                return Padding(
                                  padding: EdgeInsets.only(bottom: index == _messages.length - 1 ? 0 : 12),
                                  child: _ConversationBubble(
                                    message: message,
                                    isCurrentUser: message.senderId == widget.buyerUserId,
                                    counterpartLabel: widget.contact.displayName,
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

class _OrderConversationMessage {
  const _OrderConversationMessage({
    required this.messageId,
    required this.conversationId,
    required this.senderId,
    required this.messageText,
    required this.createdAt,
  });

  factory _OrderConversationMessage.fromMap(Map<String, dynamic> map) {
    return _OrderConversationMessage(
      messageId: _topLevelAsInt(map['message_id']),
      conversationId: _topLevelAsInt(map['conversation_id']),
      senderId: _topLevelAsInt(map['sender_id']),
      messageText: (map['message_text'] ?? '').toString().trim(),
      createdAt: _topLevelAsDateTime(map['created_at']),
    );
  }

  final int messageId;
  final int conversationId;
  final int senderId;
  final String messageText;
  final DateTime? createdAt;
}

class _SupportContactTile extends StatelessWidget {
  const _SupportContactTile({
    required this.contact,
    required this.description,
    required this.onPressed,
  });

  final _OrderSupportContact contact;
  final String description;
  final VoidCallback onPressed;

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
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: contact.isRider ? const Color(0xFFFEF3C7) : const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  contact.isRider ? Icons.local_shipping_rounded : Icons.storefront_rounded,
                  color: contact.isRider ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(contact.displayName, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(contact.roleLabel, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(description, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF475569), height: 1.45)),
          if (contact.detailLine case final detail?) ...[
            const SizedBox(height: 6),
            Text(detail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
          ],
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            label: Text('Message ${contact.isRider ? 'Rider' : contact.displayName}'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF2563EB),
              side: const BorderSide(color: Color(0xFF93C5FD)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationBubble extends StatelessWidget {
  const _ConversationBubble({
    required this.message,
    required this.isCurrentUser,
    required this.counterpartLabel,
  });

  final _OrderConversationMessage message;
  final bool isCurrentUser;
  final String counterpartLabel;

  @override
  Widget build(BuildContext context) {
    final bubbleColor = isCurrentUser ? const Color(0xFF2563EB) : Colors.white;
    final textColor = isCurrentUser ? Colors.white : const Color(0xFF0F172A);
    final subtitleColor = isCurrentUser ? Colors.white.withValues(alpha: 0.82) : const Color(0xFF64748B);

    return Align(
      alignment: isCurrentUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(18),
            border: isCurrentUser ? null : Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 12, offset: Offset(0, 6))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isCurrentUser ? 'You' : counterpartLabel, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: subtitleColor, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(message.messageText, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: textColor, height: 1.45)),
              const SizedBox(height: 8),
              Text(_formatMessageTime(message.createdAt), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: subtitleColor)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({this.title, this.subtitle, required this.child});

  final String? title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
          if (title != null) ...[
            if (subtitle != null) const SizedBox(height: 4),
            Text(title!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.stage});

  final int stage;

  @override
  Widget build(BuildContext context) {
    const steps = <String>['Order Placed', 'Shipped', 'Out for Delivery', 'Delivered'];
    const descriptions = <String>[
      'We received your order and shared it with the seller.',
      'Seller handed off your package to the courier.',
      'Your rider is on the way.',
      'Package has been delivered to the destination.',
    ];

    return Column(
      children: List.generate(steps.length, (index) {
        final stepNumber = index + 1;
        final complete = stage > stepNumber;
        final active = stage == stepNumber;
        return Padding(
          padding: EdgeInsets.only(bottom: index == steps.length - 1 ? 0 : 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 16,
                height: 16,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: complete ? const Color(0xFF16A34A) : active ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      steps[index],
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: complete ? const Color(0xFF16A34A) : active ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(descriptions[index], style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value});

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
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _TrackingStatusTabChip extends StatelessWidget {
  const _TrackingStatusTabChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFF2563EB) : Colors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
            boxShadow: selected
                ? const [BoxShadow(color: Color(0x1F2563EB), blurRadius: 16, offset: Offset(0, 8))]
                : const [BoxShadow(color: Color(0x080F172A), blurRadius: 10, offset: Offset(0, 4))],
          ),
          child: Text(
            '$label ($count)',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: selected ? Colors.white : const Color(0xFF334155),
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final int status;

  @override
  Widget build(BuildContext context) {
    final palette = _statusPalette(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: palette.$2, borderRadius: BorderRadius.circular(999)),
      child: Text(_statusText(status), style: TextStyle(color: palette.$1, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

class _OrderThumb extends StatelessWidget {
  const _OrderThumb({required this.imageUrl});

  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 76,
        height: 76,
        color: const Color(0xFFEFF6FF),
        child: imageUrl == null || imageUrl!.isEmpty
            ? const Icon(Icons.inventory_2_rounded, color: Color(0xFF2563EB))
            : Image.network(
                imageUrl!,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const Icon(Icons.inventory_2_rounded, color: Color(0xFF2563EB)),
              ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value, this.emphasized = false});

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final style = emphasized
        ? Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)
        : Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF475569));
    return Row(
      children: [
        Expanded(child: Text(label, style: style)),
        Text(value, style: style),
      ],
    );
  }
}

class _OverviewChip extends StatelessWidget {
  const _OverviewChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.message});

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
      child: Text(message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF1E3A8A), height: 1.45)),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.icon, required this.title, required this.subtitle});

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
          Text(subtitle, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45)),
        ],
      ),
    );
  }
}

int _deriveOrderStatus(List<_BuyerTrackedSuborder> suborders, int fallback) {
  if (suborders.isEmpty) {
    return fallback;
  }
  final statuses = suborders.map((suborder) => suborder.status).toList();
  if (statuses.every((status) => status == 5 || status == 6)) {
    return 6;
  }
  return statuses.reduce((left, right) => left > right ? left : right);
}

int _deriveSuborderStatus(List<_BuyerTrackedItem> items, int fallback) {
  if (items.isEmpty) {
    return fallback;
  }
  final statuses = items.map((item) => item.status).toList();
  if (statuses.every((status) => status == 5 || status == 6)) {
    return 6;
  }
  return statuses.reduce((left, right) => left > right ? left : right);
}

String _money(double value) {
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

String _formatDate(DateTime? value) {
  if (value == null) {
    return '—';
  }
  const months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[value.month - 1]} ${value.day}, ${value.year}';
}

String _formatPaymentMethod(String value) {
  final normalized = value.trim().toLowerCase();
  if (normalized == 'cod') {
    return 'Cash on Delivery';
  }
  if (normalized.isEmpty) {
    return 'Cash on Delivery';
  }
  return normalized.toUpperCase();
}

int _timelineStage(int status) {
  if (status == 2) {
    return 2;
  }
  if (status == 3) {
    return 3;
  }
  if (status == 4 || status == 6) {
    return 4;
  }
  return 1;
}

(Color, Color) _statusPalette(int status) {
  return switch (status) {
    2 => (const Color(0xFF0F766E), const Color(0xFFCCFBF1)),
    3 => (const Color(0xFFB45309), const Color(0xFFFEF3C7)),
    4 || 6 => (const Color(0xFF166534), const Color(0xFFDCFCE7)),
    5 => (const Color(0xFFB91C1C), const Color(0xFFFEE2E2)),
    7 => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
    8 => (const Color(0xFF7C2D12), const Color(0xFFFED7AA)),
    _ => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
  };
}

String _statusText(int status) {
  return switch (status) {
    2 => 'Shipped',
    3 => 'Out for Delivery',
    4 => 'Delivered',
    5 => 'Cancelled',
    6 => 'Completed',
    7 => 'Accepted',
    8 => 'Rejected',
    _ => 'Order Placed',
  };
}

String _emptyTitleForStatus(int status) {
  return switch (status) {
    7 => 'No accepted orders yet',
    2 => 'No shipped orders yet',
    3 => 'No orders out for delivery yet',
    4 => 'No delivered orders yet',
    6 => 'No completed orders yet',
    5 => 'No cancelled orders yet',
    8 => 'No rejected orders yet',
    _ => 'No orders placed yet',
  };
}

String _emptySubtitleForStatus(int status) {
  return switch (status) {
    7 => 'Once sellers accept your orders, they will appear here.',
    2 => 'Orders handed off for shipping will appear here.',
    3 => 'Orders currently on the way to you will appear here.',
    4 => 'Delivered orders waiting for your review or confirmation will appear here.',
    6 => 'Orders you already completed will appear here.',
    5 => 'Cancelled orders will appear here.',
    8 => 'Orders rejected by the seller will appear here.',
    _ => 'Orders you place will appear here while awaiting seller confirmation.',
  };
}

IconData _emptyIconForStatus(int status) {
  return switch (status) {
    7 => Icons.check_circle_outline_rounded,
    2 => Icons.local_shipping_outlined,
    3 => Icons.delivery_dining_outlined,
    4 => Icons.inventory_2_outlined,
    6 => Icons.task_alt_rounded,
    5 => Icons.cancel_outlined,
    8 => Icons.block_rounded,
    _ => Icons.shopping_bag_outlined,
  };
}

List<Map<String, dynamic>> _toMapList(dynamic rows) {
  if (rows is! List) {
    return const <Map<String, dynamic>>[];
  }
  return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
}

int _topLevelAsInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _topLevelAsDateTime(Object? value) {
  if (value is DateTime) {
    return value;
  }
  final raw = value?.toString();
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  return DateTime.tryParse(raw)?.toLocal();
}

String _formatMessageTime(DateTime? value) {
  if (value == null) {
    return 'Just now';
  }
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final meridiem = value.hour >= 12 ? 'PM' : 'AM';
  return '${_formatDate(value)} · $hour:$minute $meridiem';
}
