import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_seller_conversation_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraSellerOrdersPage extends StatefulWidget {
  const ZyntraSellerOrdersPage({super.key});

  @override
  State<ZyntraSellerOrdersPage> createState() => _ZyntraSellerOrdersPageState();
}

class _ZyntraSellerOrdersPageState extends State<ZyntraSellerOrdersPage> {
  Future<_SellerOrdersData>? _ordersFuture;
  int? _boundUserId;
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _updatingGroupIds = <int>{};
  String _searchQuery = '';
  _SellerOrdersFilter _selectedFilter = _SellerOrdersFilter.all;
  int _selectedSection = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final profile = ZyntraSessionScope.watch(context).profile;
    final userId = profile?.userId;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    if (_ordersFuture == null || _boundUserId != userId) {
      _boundUserId = userId;
      _ordersFuture = _loadOrders(profile);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    setState(() {
      _ordersFuture = _loadOrders(profile);
    });
    await _ordersFuture;
  }

  Future<void> _openConversation({
    required int orderId,
    required String orderReference,
    required int buyerUserId,
    required String buyerName,
    required String buyerEmail,
  }) async {
    final profile = ZyntraSessionScope.read(context).profile;
    final sellerUserId = profile?.userId ?? 0;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (profile?.role != ZyntraUserRole.seller || sellerUserId <= 0 || buyerUserId <= 0) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Seller messaging is unavailable for this account right now.')),
        );
      }
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ZyntraSellerConversationPage(
          sellerUserId: sellerUserId,
          buyerUserId: buyerUserId,
          buyerName: buyerName,
          buyerEmail: buyerEmail,
          orderId: orderId,
          orderReference: orderReference,
        ),
      ),
    );

    if (!mounted) {
      return;
    }
    await _reload();
  }

  Future<_SellerOrdersData> _loadOrders(ZyntraSessionProfile profile) async {
    if (profile.userId <= 0) {
      return _SellerOrdersData.empty(
        profile: profile,
        notice: 'Your seller orders are still syncing. Order groups will appear once your records are ready.',
      );
    }

    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> suborderRows = const [];
    List<Map<String, dynamic>> orderItemRows = const [];
    List<Map<String, dynamic>> productRows = const [];
    List<Map<String, dynamic>> attachmentRows = const [];
    List<Map<String, dynamic>> orderRows = const [];
    List<Map<String, dynamic>> buyerRows = const [];
    List<Map<String, dynamic>> conversationRows = const [];
    List<Map<String, dynamic>> conversationMessageRows = const [];

    try {
      final rows = await client
          .from('order_suborders')
          .select('suborder_id, order_id, seller_id, reference, status, subtotal, shipping_fee, tax_amount, total_amount, created_at, updated_at, pickup_status')
          .eq('seller_id', profile.userId)
          .order('updated_at', ascending: false);
      suborderRows = _mapRows(rows);
    } catch (_) {
      return _SellerOrdersData.empty(
        profile: profile,
        notice: 'Live seller order groups are unavailable right now.',
      );
    }

    final suborderIds = suborderRows.map((row) => _asInt(row['suborder_id'])).where((id) => id > 0).toList();

    if (suborderIds.isNotEmpty) {
      try {
        final rows = await client
            .from('order_items')
            .select('order_items_id, product_id, user_id, suborder_id, quantity, reference, status')
            .inFilter('suborder_id', suborderIds)
            .order('order_items_id', ascending: true);
        orderItemRows = _mapRows(rows);
      } catch (_) {
        notice = 'Some order item details are unavailable right now.';
      }
    }

    final productIds = orderItemRows.map((row) => _asInt(row['product_id'])).where((id) => id > 0).toSet().toList();
    if (productIds.isNotEmpty) {
      try {
        final rows = await client
            .from('products')
            .select('product_id, product_name, price, qty, status')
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
        notice ??= 'Some product media is unavailable right now.';
      }
    }

    try {
      final rows = await client
          .from('conversations')
          .select('conversation_id, buyer_id, seller_id, order_id, updated_at')
          .eq('seller_id', profile.userId)
          .order('updated_at', ascending: false)
          .limit(50);
      conversationRows = _mapRows(rows);
    } catch (_) {
      notice ??= 'Seller messages are unavailable right now.';
    }

    final orderIds = <int>{
      ...suborderRows.map((row) => _asInt(row['order_id'])).where((id) => id > 0),
      ...conversationRows.map((row) => _asInt(row['order_id'])).where((id) => id > 0),
    }.toList();

    if (orderIds.isNotEmpty) {
      try {
        final rows = await client
            .from('orders')
            .select('order_id, user_id, reference, created_at')
            .inFilter('order_id', orderIds);
        orderRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some buyer order details are unavailable right now.';
      }
    }

    final buyerIds = <int>{
      ...orderRows.map((row) => _asInt(row['user_id'])).where((id) => id > 0),
      ...conversationRows.map((row) => _asInt(row['buyer_id'])).where((id) => id > 0),
    }.toList();
    if (buyerIds.isNotEmpty) {
      try {
        final rows = await client
            .from('users')
            .select('user_id, firstname, lastname, email, phone')
            .inFilter('user_id', buyerIds);
        buyerRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Buyer details are unavailable in the mobile view right now.';
      }
    }

    final conversationIds = conversationRows.map((row) => _asInt(row['conversation_id'])).where((id) => id > 0).toList();
    if (conversationIds.isNotEmpty) {
      try {
        final rows = await client
            .from('conversation_messages')
            .select('conversation_id, message_id, sender_id, message_text, is_read, created_at')
            .inFilter('conversation_id', conversationIds)
            .order('message_id', ascending: false);
        conversationMessageRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some seller messages are unavailable right now.';
      }
    }

    final productById = <int, Map<String, dynamic>>{
      for (final row in productRows) _asInt(row['product_id']): row,
    };
    final imageByProductId = <int, String>{};
    for (final row in attachmentRows) {
      final productId = _asInt(row['product_id']);
      final resolvedUrl = ZyntraMediaResolver.resolveProductAttachment(row['attachment']);
      if (productId > 0 && resolvedUrl != null && !imageByProductId.containsKey(productId)) {
        imageByProductId[productId] = resolvedUrl;
      }
    }
    final orderById = <int, Map<String, dynamic>>{
      for (final row in orderRows) _asInt(row['order_id']): row,
    };
    final buyerById = <int, Map<String, dynamic>>{
      for (final row in buyerRows) _asInt(row['user_id']): row,
    };
    final latestMessageByConversation = <int, Map<String, dynamic>>{};
    final unreadCountByConversation = <int, int>{};
    for (final row in conversationMessageRows) {
      final conversationId = _asInt(row['conversation_id']);
      if (conversationId <= 0) {
        continue;
      }
      latestMessageByConversation.putIfAbsent(conversationId, () => row);
      if (_asInt(row['sender_id']) != profile.userId && !_asBool(row['is_read'])) {
        unreadCountByConversation[conversationId] = (unreadCountByConversation[conversationId] ?? 0) + 1;
      }
    }

    final itemsBySuborder = <int, List<_SellerOrderLine>>{};
    for (final row in orderItemRows) {
      final suborderId = _asInt(row['suborder_id']);
      final productId = _asInt(row['product_id']);
      final quantity = _asInt(row['quantity']);
      final product = productById[productId];
      final unitPrice = _asDouble(product?['price']);
      final line = _SellerOrderLine(
        orderItemId: _asInt(row['order_items_id']),
        productId: productId,
        productName: (product?['product_name'] ?? 'Unnamed product').toString(),
        imageUrl: imageByProductId[productId],
        quantity: quantity,
        status: _asInt(row['status']),
        lineReference: (row['reference'] ?? '—').toString(),
        unitPrice: unitPrice,
        lineTotal: unitPrice * quantity,
      );
      itemsBySuborder.putIfAbsent(suborderId, () => <_SellerOrderLine>[]).add(line);
    }

    var readyToAccept = 0;
    var readyToShip = 0;
    var inTransit = 0;
    final groups = <_SellerOrderGroup>[];
    final conversations = <_SellerConversationSummary>[];

    for (final row in suborderRows) {
      final suborderId = _asInt(row['suborder_id']);
      final orderId = _asInt(row['order_id']);
      final order = orderById[orderId];
      final buyer = buyerById[_asInt(order?['user_id'])];
      final groupStatus = _asInt(row['status']);
      final pickupStatus = _asInt(row['pickup_status']);
      if (groupStatus == 1) {
        readyToAccept += 1;
      }
      if (groupStatus == 7) {
        readyToShip += 1;
      }
      if (groupStatus == 2 || groupStatus == 3 || pickupStatus == 3) {
        inTransit += 1;
      }

      final buyerName = _fullName(buyer?['firstname'], buyer?['lastname']);
      final itemList = itemsBySuborder[suborderId] ?? const <_SellerOrderLine>[];
      final searchText = [
        (order?['reference'] ?? row['reference'] ?? '').toString(),
        buyerName,
        (buyer?['email'] ?? '').toString(),
        ...itemList.map((item) => item.productName),
      ].join(' ').toLowerCase();

      groups.add(
        _SellerOrderGroup(
          suborderId: suborderId,
          orderId: orderId,
          reference: (order?['reference'] ?? row['reference'] ?? '—').toString(),
          subReference: (row['reference'] ?? '—').toString(),
          buyerUserId: _asInt(order?['user_id']),
          buyerName: buyerName.isEmpty ? 'Buyer details unavailable' : buyerName,
          buyerEmail: (buyer?['email'] ?? '').toString(),
          buyerPhone: (buyer?['phone'] ?? '').toString(),
          groupStatus: groupStatus,
          pickupStatus: pickupStatus,
          shippingFee: _asDouble(row['shipping_fee']),
          subtotal: _asDouble(row['subtotal']),
          taxAmount: _asDouble(row['tax_amount']),
          totalAmount: _asDouble(row['total_amount']),
          updatedAt: _asDateTime(row['updated_at']),
          createdAt: _asDateTime(row['created_at']),
          itemList: itemList,
          searchText: searchText,
        ),
      );
    }

    for (final row in conversationRows) {
      final conversationId = _asInt(row['conversation_id']);
      final buyerUserId = _asInt(row['buyer_id']);
      final orderId = _asInt(row['order_id']);
      final buyer = buyerById[buyerUserId];
      final order = orderById[orderId];
      final lastMessage = latestMessageByConversation[conversationId];
      final buyerName = _fullName(buyer?['firstname'], buyer?['lastname']);
      final displayName = buyerName.isEmpty ? 'Buyer #$buyerUserId' : buyerName;
      final preview = (lastMessage?['message_text'] ?? 'Open the conversation to start chatting.').toString().trim();
      final searchText = [
        displayName,
        (buyer?['email'] ?? '').toString(),
        (order?['reference'] ?? '').toString(),
        preview,
      ].join(' ').toLowerCase();

      conversations.add(
        _SellerConversationSummary(
          conversationId: conversationId,
          orderId: orderId,
          orderReference: (order?['reference'] ?? '—').toString(),
          buyerUserId: buyerUserId,
          buyerName: displayName,
          buyerEmail: (buyer?['email'] ?? '').toString(),
          lastMessage: preview.isEmpty ? 'Open the conversation to start chatting.' : preview,
          lastMessageAt: _asDateTime(lastMessage?['created_at']) ?? _asDateTime(row['updated_at']),
          unreadCount: unreadCountByConversation[conversationId] ?? 0,
          searchText: searchText,
        ),
      );
    }

    groups.sort((a, b) => (b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
    conversations.sort((a, b) => (b.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(a.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0)));

    return _SellerOrdersData(
      profile: profile,
      notice: notice,
      groups: groups,
      conversations: conversations,
      readyToAccept: readyToAccept,
      readyToShip: readyToShip,
      inTransit: inTransit,
    );
  }

  Future<void> _handleManageGroup(_SellerOrderGroup group) async {
    final actions = _allowedActions(group.groupStatus);
    if (actions.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No available actions for this order group right now.')),
      );
      return;
    }

    final action = await showModalBottomSheet<_SellerStatusAction>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Manage order status', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(group.subReference, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
                const SizedBox(height: 16),
                ...actions.map(
                  (entry) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.of(context).pop(entry),
                      child: Ink(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: entry.color.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(entry.icon, color: entry.color),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(entry.label, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text(entry.description, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null) {
      return;
    }

    await _updateGroupStatus(group, action);
  }

  Future<void> _updateGroupStatus(_SellerOrderGroup group, _SellerStatusAction action) async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }

    setState(() {
      _updatingGroupIds.add(group.suborderId);
    });

    try {
      final client = Supabase.instance.client;
      await client.rpc(
        'seller_update_suborder_status',
        params: {
          'p_suborder_id': group.suborderId,
          'p_status': action.status,
        },
      );
      await _reload();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Order group marked as ${action.label.toLowerCase()}.')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message.isEmpty ? 'Unable to update this order group right now.' : error.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update this order group right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _updatingGroupIds.remove(group.suborderId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    if (profile == null) {
      return const ColoredBox(
        color: Color(0xFFF6F8FC),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (profile.role != ZyntraUserRole.seller) {
      return const SizedBox.shrink();
    }

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: FutureBuilder<_SellerOrdersData>(
          future: _ordersFuture,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: _SellerOrdersBody(
                        data: data,
                        searchController: _searchController,
                        searchQuery: _searchQuery,
                        selectedFilter: _selectedFilter,
                        selectedSection: _selectedSection,
                        updatingGroupIds: _updatingGroupIds,
                        onSearchChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                        onFilterChanged: (value) {
                          setState(() {
                            _selectedFilter = value;
                          });
                        },
                        onSectionChanged: (value) {
                          setState(() {
                            _selectedSection = value;
                          });
                        },
                        onManageGroup: _handleManageGroup,
                        onOpenConversation: _openConversation,
                      ),
                    ),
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

class _SellerOrdersBody extends StatelessWidget {
  const _SellerOrdersBody({
    required this.data,
    required this.searchController,
    required this.searchQuery,
    required this.selectedFilter,
    required this.selectedSection,
    required this.updatingGroupIds,
    required this.onSearchChanged,
    required this.onFilterChanged,
    required this.onSectionChanged,
    required this.onManageGroup,
    required this.onOpenConversation,
  });

  final _SellerOrdersData data;
  final TextEditingController searchController;
  final String searchQuery;
  final _SellerOrdersFilter selectedFilter;
  final int selectedSection;
  final Set<int> updatingGroupIds;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<_SellerOrdersFilter> onFilterChanged;
  final ValueChanged<int> onSectionChanged;
  final ValueChanged<_SellerOrderGroup> onManageGroup;
  final Future<void> Function({required int orderId, required String orderReference, required int buyerUserId, required String buyerName, required String buyerEmail}) onOpenConversation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleGroups = data.groups.where((group) {
      final matchesSearch = searchQuery.trim().isEmpty || group.searchText.contains(searchQuery.trim().toLowerCase());
      final matchesFilter = switch (selectedFilter) {
        _SellerOrdersFilter.all => true,
        _SellerOrdersFilter.awaitingAcceptance => group.groupStatus == 1,
        _SellerOrdersFilter.readyToShip => group.groupStatus == 7,
        _SellerOrdersFilter.inTransit => group.groupStatus == 2 || group.groupStatus == 3 || group.pickupStatus == 3,
      };
      return matchesSearch && matchesFilter;
    }).toList();
    final visibleConversations = data.conversations.where((conversation) {
      return searchQuery.trim().isEmpty || conversation.searchText.contains(searchQuery.trim().toLowerCase());
    }).toList();
    final totalUnreadMessages = data.conversations.fold<int>(0, (sum, item) => sum + item.unreadCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _OrdersHero(data: data),
        if (data.notice != null) ...[
          const SizedBox(height: 16),
          _NoticeCard(message: data.notice!),
        ],
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Fulfillment snapshot',
          subtitle: 'A quick pulse on incoming groups, dispatch-ready orders, and deliveries already moving.',
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              _SummaryCard(
                label: 'Awaiting acceptance',
                value: '${data.readyToAccept}',
                helper: 'Fresh groups waiting for your response',
                icon: Icons.mark_email_unread_rounded,
                color: const Color(0xFF2563EB),
              ),
              const SizedBox(width: 14),
              _SummaryCard(
                label: 'Ready to ship',
                value: '${data.readyToShip}',
                helper: 'Accepted groups waiting for dispatch',
                icon: Icons.inventory_2_rounded,
                color: const Color(0xFF4338CA),
              ),
              const SizedBox(width: 14),
              _SummaryCard(
                label: 'En route to buyer',
                value: '${data.inTransit}',
                helper: 'Orders currently in transit',
                icon: Icons.local_shipping_rounded,
                color: const Color(0xFF16A34A),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Orders workspace',
          subtitle: 'Switch between fulfillment groups and buyer messages in one seller workspace.',
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [
              BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: _OrdersSegmentButton(
                  label: 'Order Groups',
                  icon: Icons.receipt_long_rounded,
                  count: data.groups.length,
                  active: selectedSection == 0,
                  onTap: () => onSectionChanged(0),
                ),
              ),
              Expanded(
                child: _OrdersSegmentButton(
                  label: 'Messages',
                  icon: Icons.chat_bubble_outline_rounded,
                  count: totalUnreadMessages,
                  active: selectedSection == 1,
                  onTap: () => onSectionChanged(1),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SearchField(controller: searchController, onChanged: onSearchChanged),
        if (selectedSection == 0) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _SellerOrdersFilter.values
                .map(
                  (filter) => _FilterChipButton(
                    label: filter.label,
                    selected: selectedFilter == filter,
                    onTap: () => onFilterChanged(filter),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 18),
          if (visibleGroups.isEmpty)
            _EmptyOrdersState(query: searchQuery)
          else
            ...visibleGroups.map(
              (group) => Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _OrderGroupCard(
                  group: group,
                  theme: theme,
                  isUpdating: updatingGroupIds.contains(group.suborderId),
                  onManage: () => onManageGroup(group),
                  onMessageBuyer: () => onOpenConversation(
                    orderId: group.orderId,
                    orderReference: group.reference,
                    buyerUserId: group.buyerUserId,
                    buyerName: group.buyerName,
                    buyerEmail: group.buyerEmail,
                  ),
                ),
              ),
            ),
        ] else ...[
          const SizedBox(height: 18),
          if (visibleConversations.isEmpty)
            _EmptyMessagesState(query: searchQuery)
          else
            ...visibleConversations.map(
              (conversation) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _ConversationSummaryCard(
                  conversation: conversation,
                  onTap: () => onOpenConversation(
                    orderId: conversation.orderId,
                    orderReference: conversation.orderReference,
                    buyerUserId: conversation.buyerUserId,
                    buyerName: conversation.buyerName,
                    buyerEmail: conversation.buyerEmail,
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _OrdersHero extends StatelessWidget {
  const _OrdersHero({required this.data});

  final _SellerOrdersData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seller = data.profile.sellerProfile;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1D4ED8), Color(0xFF4338CA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(32),
        boxShadow: const [
          BoxShadow(
            color: Color(0x331D4ED8),
            blurRadius: 28,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(22),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.receipt_long_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Fulfillment control',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.74),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      seller?.storeName ?? 'Seller orders',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Accept, dispatch, and monitor every seller order group from one mobile-first workspace.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.84),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _HeroChip(icon: Icons.shopping_bag_rounded, label: '${data.groups.length} active groups'),
              _HeroChip(icon: Icons.mark_email_unread_rounded, label: '${data.readyToAccept} need a response'),
              _HeroChip(icon: Icons.send_rounded, label: '${data.readyToShip} ready for dispatch'),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.value,
    required this.helper,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final String helper;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 240,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: const Color(0xFF64748B),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(helper, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
        ],
      ),
    );
  }
}

class _OrderGroupCard extends StatelessWidget {
  const _OrderGroupCard({
    required this.group,
    required this.theme,
    required this.isUpdating,
    required this.onManage,
    required this.onMessageBuyer,
  });

  final _SellerOrderGroup group;
  final ThemeData theme;
  final bool isUpdating;
  final VoidCallback onManage;
  final VoidCallback onMessageBuyer;

  @override
  Widget build(BuildContext context) {
    final statusTone = _statusColor(group.groupStatus);
    final canManage = _allowedActions(group.groupStatus).isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 14,
            alignment: WrapAlignment.spaceBetween,
            children: [
              SizedBox(
                width: 420,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Reference', style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFF64748B), fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(group.reference, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      'Buyer: ${group.buyerName}${group.buyerEmail.isEmpty ? '' : ' · ${group.buyerEmail}'}${group.buyerPhone.isEmpty ? '' : ' · ${group.buyerPhone}'}',
                      style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 250,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: statusTone.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _statusLabel(group.groupStatus),
                          style: TextStyle(color: statusTone, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('Updated ${_relative(group.updatedAt)}', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    Text('Shipping fee ${group.shippingFee == 0 ? 'Free' : _money(group.shippingFee)}', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    Text('Convenience fee ${_money(group.taxAmount)}', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    Text('Suborder total ${_money(group.totalAmount)}', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(20),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 360;
                final actionButtons = Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: group.buyerUserId <= 0 ? null : onMessageBuyer,
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      label: const Text('Message Buyer'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                        side: const BorderSide(color: Color(0xFF93C5FD)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      ),
                    ),
                    if (canManage)
                      FilledButton.icon(
                        onPressed: isUpdating ? null : onManage,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        ),
                        icon: isUpdating
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.tune_rounded),
                        label: Text(isUpdating ? 'Updating...' : 'Manage'),
                      )
                    else
                      Text('No actions available', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF94A3B8))),
                  ],
                );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: _MiniMetric(label: 'Items', value: '${group.itemList.length}'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 5,
                          child: _MiniMetric(label: 'Sub-ref', value: group.subReference, maxLines: 1),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 12),
                          Flexible(child: Align(alignment: Alignment.centerRight, child: actionButtons)),
                        ],
                      ],
                    ),
                    if (compact) ...[
                      const SizedBox(height: 12),
                      SizedBox(width: double.infinity, child: actionButtons),
                    ],
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          if (group.itemList.isEmpty)
            Text('No item lines available in mobile view yet.', style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)))
          else
            ...group.itemList.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _OrderLineCard(item: item),
              ),
            ),
        ],
      ),
    );
  }
}

class _OrderLineCard extends StatelessWidget {
  const _OrderLineCard({required this.item});

  final _SellerOrderLine item;

  Widget _thumbnailFallback() {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: const Color(0xFFE0E7FF),
        borderRadius: BorderRadius.circular(18),
      ),
      child: const Icon(Icons.inventory_2_rounded, color: Color(0xFF4338CA)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = _statusColor(item.status);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.network(
                item.imageUrl!,
                width: 56,
                height: 56,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => _thumbnailFallback(),
              ),
            )
          else
            _thumbnailFallback(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.productName, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  '${_money(item.unitPrice)} · ${item.quantity} pc(s)',
                  style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(_statusLabel(item.status), style: TextStyle(color: tone, fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE2E8F0),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(item.lineReference, style: const TextStyle(color: Color(0xFF334155), fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('Line total', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
              const SizedBox(height: 4),
              Text(_money(item.lineTotal), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value, this.maxLines = 2});

  final String label;
  final String value;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF64748B), fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: 'Search reference, buyer, or product',
        prefixIcon: const Icon(Icons.search_rounded),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.2),
        ),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : const Color(0xFF334155),
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _OrdersSegmentButton extends StatelessWidget {
  const _OrdersSegmentButton({
    required this.label,
    required this.icon,
    required this.count,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int count;
  final bool active;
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

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45)),
      ],
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        ],
      ),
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFDBEAFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF334155), height: 1.45))),
        ],
      ),
    );
  }
}

class _EmptyOrdersState extends StatelessWidget {
  const _EmptyOrdersState({required this.query});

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
        border: Border.all(color: const Color(0xFFE5E7EB)),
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
            child: const Icon(Icons.search_off_rounded, color: Color(0xFF4338CA), size: 28),
          ),
          const SizedBox(height: 14),
          Text('No order groups found', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            query.trim().isEmpty
                ? 'Seller order groups will appear here once buyers place orders for your products.'
                : 'Try another search term or switch filters to see more results.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _EmptyMessagesState extends StatelessWidget {
  const _EmptyMessagesState({required this.query});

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
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF2563EB), size: 28),
          ),
          const SizedBox(height: 14),
          Text('No buyer messages yet', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            query.trim().isEmpty
                ? 'Use the Message Buyer button on an order group to start a conversation.'
                : 'Try another search term to find an existing conversation.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _ConversationSummaryCard extends StatelessWidget {
  const _ConversationSummaryCard({required this.conversation, required this.onTap});

  final _SellerConversationSummary conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(26),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(26),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0xFFE5E7EB)),
            boxShadow: const [
              BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(Icons.person_outline_rounded, color: Color(0xFF2563EB)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(conversation.buyerName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(
                          'Order #${conversation.orderReference}',
                          style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                        ),
                        if (conversation.buyerEmail.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            conversation.buyerEmail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(_relative(conversation.lastMessageAt), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                      if (conversation.unreadCount > 0) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDC2626),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            conversation.unreadCount > 99 ? '99+' : '${conversation.unreadCount}',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                conversation.lastMessage,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF475569), height: 1.45),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: onTap,
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    label: const Text('Open Chat'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2563EB),
                      side: const BorderSide(color: Color(0xFF93C5FD)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SellerOrdersData {
  const _SellerOrdersData({
    required this.profile,
    required this.notice,
    required this.groups,
    required this.conversations,
    required this.readyToAccept,
    required this.readyToShip,
    required this.inTransit,
  });

  factory _SellerOrdersData.empty({required ZyntraSessionProfile profile, required String notice}) {
    return _SellerOrdersData(
      profile: profile,
      notice: notice,
      groups: const <_SellerOrderGroup>[],
      conversations: const <_SellerConversationSummary>[],
      readyToAccept: 0,
      readyToShip: 0,
      inTransit: 0,
    );
  }

  final ZyntraSessionProfile profile;
  final String? notice;
  final List<_SellerOrderGroup> groups;
  final List<_SellerConversationSummary> conversations;
  final int readyToAccept;
  final int readyToShip;
  final int inTransit;
}

class _SellerOrderGroup {
  const _SellerOrderGroup({
    required this.suborderId,
    required this.orderId,
    required this.reference,
    required this.subReference,
    required this.buyerUserId,
    required this.buyerName,
    required this.buyerEmail,
    required this.buyerPhone,
    required this.groupStatus,
    required this.pickupStatus,
    required this.shippingFee,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    required this.updatedAt,
    required this.createdAt,
    required this.itemList,
    required this.searchText,
  });

  final int suborderId;
  final int orderId;
  final String reference;
  final String subReference;
  final int buyerUserId;
  final String buyerName;
  final String buyerEmail;
  final String buyerPhone;
  final int groupStatus;
  final int pickupStatus;
  final double shippingFee;
  final double subtotal;
  final double taxAmount;
  final double totalAmount;
  final DateTime? updatedAt;
  final DateTime? createdAt;
  final List<_SellerOrderLine> itemList;
  final String searchText;
}

class _SellerConversationSummary {
  const _SellerConversationSummary({
    required this.conversationId,
    required this.orderId,
    required this.orderReference,
    required this.buyerUserId,
    required this.buyerName,
    required this.buyerEmail,
    required this.lastMessage,
    required this.lastMessageAt,
    required this.unreadCount,
    required this.searchText,
  });

  final int conversationId;
  final int orderId;
  final String orderReference;
  final int buyerUserId;
  final String buyerName;
  final String buyerEmail;
  final String lastMessage;
  final DateTime? lastMessageAt;
  final int unreadCount;
  final String searchText;
}

class _SellerOrderLine {
  const _SellerOrderLine({
    required this.orderItemId,
    required this.productId,
    required this.productName,
    required this.imageUrl,
    required this.quantity,
    required this.status,
    required this.lineReference,
    required this.unitPrice,
    required this.lineTotal,
  });

  final int orderItemId;
  final int productId;
  final String productName;
  final String? imageUrl;
  final int quantity;
  final int status;
  final String lineReference;
  final double unitPrice;
  final double lineTotal;
}

class _SellerStatusAction {
  const _SellerStatusAction({
    required this.status,
    required this.label,
    required this.description,
    required this.icon,
    required this.color,
  });

  final int status;
  final String label;
  final String description;
  final IconData icon;
  final Color color;
}

enum _SellerOrdersFilter {
  all('All groups'),
  awaitingAcceptance('Awaiting acceptance'),
  readyToShip('Ready to ship'),
  inTransit('En route');

  const _SellerOrdersFilter(this.label);

  final String label;
}

List<_SellerStatusAction> _allowedActions(int status) {
  return switch (status) {
    1 => const [
        _SellerStatusAction(
          status: 7,
          label: 'Accept',
          description: 'Confirm you are taking this order and preparing it for shipment.',
          icon: Icons.check_circle_rounded,
          color: Color(0xFF16A34A),
        ),
        _SellerStatusAction(
          status: 8,
          label: 'Reject',
          description: 'Decline this order group if it cannot be fulfilled.',
          icon: Icons.cancel_rounded,
          color: Color(0xFFDC2626),
        ),
      ],
    7 => const [
        _SellerStatusAction(
          status: 2,
          label: 'Shipped',
          description: 'Mark this group as dispatched and ready for courier handling.',
          icon: Icons.local_shipping_rounded,
          color: Color(0xFF2563EB),
        ),
      ],
    _ => const <_SellerStatusAction>[],
  };
}

List<Map<String, dynamic>> _mapRows(dynamic rows) {
  return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const [];
}

int _asInt(Object? value) => value is int ? value : int.tryParse('${value ?? ''}') ?? 0;

double _asDouble(Object? value) => value is num ? value.toDouble() : double.tryParse('${value ?? ''}') ?? 0;

bool _asBool(Object? value) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  final normalized = (value ?? '').toString().trim().toLowerCase();
  return normalized == '1' || normalized == 'true' || normalized == 't' || normalized == 'yes';
}

DateTime? _asDateTime(Object? value) => value == null ? null : DateTime.tryParse(value.toString());

String _fullName(Object? firstName, Object? lastName) {
  final first = (firstName ?? '').toString().trim();
  final last = (lastName ?? '').toString().trim();
  return [first, last].where((part) => part.isNotEmpty).join(' ');
}

String _statusLabel(int status) {
  return switch (status) {
    1 => 'Order placed',
    2 => 'Shipped',
    3 => 'Out for delivery',
    4 => 'Delivered',
    5 => 'Cancelled',
    6 => 'Completed',
    7 => 'Accepted',
    8 => 'Rejected',
    _ => 'Unknown',
  };
}

Color _statusColor(int status) {
  return switch (status) {
    1 => const Color(0xFF2563EB),
    2 => const Color(0xFF0EA5E9),
    3 => const Color(0xFF16A34A),
    4 => const Color(0xFF16A34A),
    5 => const Color(0xFFDC2626),
    6 => const Color(0xFF15803D),
    7 => const Color(0xFF4338CA),
    8 => const Color(0xFFB91C1C),
    _ => const Color(0xFF64748B),
  };
}

String _money(double value) {
  final fixed = value.toStringAsFixed(2);
  final parts = fixed.split('.');
  final chars = parts.first.split('').reversed.toList();
  final buffer = StringBuffer();
  for (var index = 0; index < chars.length; index += 1) {
    if (index > 0 && index % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(chars[index]);
  }
  return '₱${buffer.toString().split('').reversed.join()}.${parts[1]}';
}

String _dateTimeLabel(DateTime? value) {
  if (value == null) {
    return '—';
  }
  return '${_month(value.month)} ${value.day.toString().padLeft(2, '0')}, ${value.year} ${_hourMinute(value)}';
}

String _relative(DateTime? value) {
  if (value == null) {
    return 'just now';
  }
  final diff = DateTime.now().difference(value);
  if (diff.inMinutes < 1) {
    return 'just now';
  }
  if (diff.inHours < 1) {
    return '${diff.inMinutes}m ago';
  }
  if (diff.inDays < 1) {
    return '${diff.inHours}h ago';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}d ago';
  }
  return _dateTimeLabel(value);
}

String _hourMinute(DateTime value) {
  final hour = value.hour > 12 ? value.hour - 12 : (value.hour == 0 ? 12 : value.hour);
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:${value.minute.toString().padLeft(2, '0')} $suffix';
}

String _month(int month) {
  return const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];
}
