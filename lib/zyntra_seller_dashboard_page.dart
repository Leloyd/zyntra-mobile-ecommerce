import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraSellerDashboardPage extends StatefulWidget {
  const ZyntraSellerDashboardPage({super.key});

  @override
  State<ZyntraSellerDashboardPage> createState() => _ZyntraSellerDashboardPageState();
}

class _ZyntraSellerDashboardPageState extends State<ZyntraSellerDashboardPage> {
  Future<_SellerDashboardData>? _dashboardFuture;
  int? _boundUserId;
  bool _isSubmittingWithdrawal = false;
  int _selectedInsightSection = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final profile = ZyntraSessionScope.watch(context).profile;
    final userId = profile?.userId;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    if (_dashboardFuture == null || _boundUserId != userId) {
      _boundUserId = userId;
      _dashboardFuture = _loadDashboard(profile);
    }
  }

  Future<void> _reload() async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    setState(() {
      _dashboardFuture = _loadDashboard(profile);
    });
    await _dashboardFuture;
  }

  Future<void> _requestWithdrawal(_SellerDashboardData data) async {
    if (_isSubmittingWithdrawal) {
      return;
    }

    final draft = await _showWithdrawalRequestSheet(
      context,
      availableBalance: data.availableWalletBalance,
    );
    if (draft == null) {
      return;
    }

    if (!mounted) {
      return;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _isSubmittingWithdrawal = true;
    });

    try {
      await Supabase.instance.client.rpc(
        'seller_request_withdrawal',
        params: {
          'p_amount': draft.amount,
          'p_payout_notes': draft.payoutNotes,
        },
      );
      if (!mounted) {
        return;
      }
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Withdrawal request sent to admin.')),
        );
      }
      await _reload();
    } on PostgrestException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to submit withdrawal right now.' : error.message)),
        );
      }
    } catch (_) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to submit withdrawal right now.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmittingWithdrawal = false;
        });
      }
    }
  }

  Future<_SellerDashboardData> _loadDashboard(ZyntraSessionProfile profile) async {
    if (profile.userId <= 0) {
      return _SellerDashboardData.empty(
        profile: profile,
        notice: 'Your seller dashboard is still syncing. Live store metrics will appear once your records are ready.',
      );
    }

    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> orderRows = const [];
    List<Map<String, dynamic>> productRows = const [];
    List<Map<String, dynamic>> notificationRows = const [];
    var walletAvailable = 0.0;
    var walletPending = 0.0;
    DateTime? walletLastRequestedAt;

    try {
      final rows = await client
          .from('order_suborders')
          .select('reference, status, subtotal, total_amount, updated_at')
          .eq('seller_id', profile.userId)
          .order('updated_at', ascending: false);
      orderRows = _mapRows(rows);
    } catch (_) {
      notice = 'Some live dashboard data is unavailable right now.';
    }

    try {
      final rows = await client
          .from('products')
          .select('product_name, qty, status, updated_at')
          .eq('user_id', profile.userId)
          .order('updated_at', ascending: false);
      productRows = _mapRows(rows);
    } catch (_) {
      notice ??= 'Some live dashboard data is unavailable right now.';
    }

    try {
      final rows = await client
          .from('notifications')
          .select('notification_id, title, message, created_at')
          .eq('user_id', profile.userId)
          .order('created_at', ascending: false)
          .limit(5);
      notificationRows = _mapRows(rows);
    } catch (_) {
      notice ??= 'Some live dashboard data is unavailable right now.';
    }

    try {
      final walletPayload = await client.rpc('get_seller_wallet_summary');
      if (walletPayload is Map) {
        final walletMap = Map<String, dynamic>.from(walletPayload);
        walletAvailable = _asDouble(walletMap['available_balance']);
        walletPending = _asDouble(walletMap['pending_withdrawals']);
        walletLastRequestedAt = _asDateTime(walletMap['last_requested_at']);
      }
    } catch (_) {
      notice ??= 'Some live dashboard data is unavailable right now.';
    }

    var totalRevenue = 0.0;
    var completedRevenue = 0.0;
    var processingRevenue = 0.0;
    var cancelledRevenue = 0.0;
    var completedOrders = 0;
    var processingOrders = 0;
    var cancelledOrders = 0;

    final recentOrders = <_SellerOrder>[];
    for (final row in orderRows) {
      final status = _asInt(row['status']);
      final subtotal = _asDouble(row['subtotal']);
      final amount = _asDouble(row['total_amount']);
      totalRevenue += amount;
      if (_isCompleted(status)) {
        completedOrders += 1;
        completedRevenue += subtotal;
      } else if (_isProcessing(status)) {
        processingOrders += 1;
        processingRevenue += amount;
      } else if (_isCancelled(status)) {
        cancelledOrders += 1;
        cancelledRevenue += amount;
      }
      if (recentOrders.length < 3) {
        recentOrders.add(
          _SellerOrder(
            reference: (row['reference'] ?? '—').toString(),
            status: status,
            totalAmount: amount,
            updatedAt: _asDateTime(row['updated_at']),
          ),
        );
      }
    }

    final products = productRows
        .map(
          (row) => _SellerProduct(
            name: (row['product_name'] ?? 'Unnamed product').toString(),
            quantity: _asInt(row['qty']),
            status: _asInt(row['status']),
            updatedAt: _asDateTime(row['updated_at']),
          ),
        )
        .toList();
    final totalInventory = products.fold<int>(0, (sum, item) => sum + item.quantity);
    final liveProducts = products.where((item) => item.status == 1).length;
    final lowStock = [...products]..sort((a, b) => a.quantity.compareTo(b.quantity));

    final notifications = notificationRows
        .map(
          (row) => _SellerNotification(
            id: _asInt(row['notification_id']),
            title: (row['title'] ?? 'Store update').toString(),
            message: (row['message'] ?? 'No details available.').toString(),
            createdAt: _asDateTime(row['created_at']),
          ),
        )
        .toList();

    return _SellerDashboardData(
      profile: profile,
      notice: notice,
      totalOrders: orderRows.length,
      totalRevenue: totalRevenue,
      completedOrders: completedOrders,
      processingOrders: processingOrders,
      cancelledOrders: cancelledOrders,
      completedRevenue: completedRevenue,
      processingRevenue: processingRevenue,
      cancelledRevenue: cancelledRevenue,
      liveProducts: liveProducts,
      totalInventory: totalInventory,
      recentOrders: recentOrders,
      lowStockProducts: lowStock.take(5).toList(),
      notifications: notifications,
      availableWalletBalance: walletAvailable,
      pendingWalletBalance: walletPending,
      lastWalletRequestAt: walletLastRequestedAt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    if (profile == null) {
      return const ColoredBox(color: Color(0xFFF6F8FC), child: Center(child: CircularProgressIndicator()));
    }
    if (profile.role != ZyntraUserRole.seller) {
      return const SizedBox.shrink();
    }

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: FutureBuilder<_SellerDashboardData>(
          future: _dashboardFuture,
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
                      constraints: const BoxConstraints(maxWidth: 1100),
                      child: _DashboardBody(
                        data: data,
                        isSubmittingWithdrawal: _isSubmittingWithdrawal,
                        onRequestWithdrawal: () => _requestWithdrawal(data),
                        selectedInsightSection: _selectedInsightSection,
                        onSelectInsightSection: (value) {
                          setState(() {
                            _selectedInsightSection = value;
                          });
                        },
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

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({
    required this.data,
    required this.isSubmittingWithdrawal,
    required this.onRequestWithdrawal,
    required this.selectedInsightSection,
    required this.onSelectInsightSection,
  });

  final _SellerDashboardData data;
  final bool isSubmittingWithdrawal;
  final VoidCallback onRequestWithdrawal;
  final int selectedInsightSection;
  final ValueChanged<int> onSelectInsightSection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seller = data.profile.sellerProfile;
    final statusText = _sellerStatusText(seller?.status);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final isTablet = maxWidth >= 760;
        final statCardWidth = isTablet
            ? ((maxWidth - 14) / 2).clamp(240.0, 320.0).toDouble()
            : (maxWidth * 0.72).clamp(210.0, 280.0).toDouble();
        final pipelineCardWidth = isTablet
            ? ((maxWidth - 28) / 3).clamp(210.0, 280.0).toDouble()
            : (maxWidth * 0.68).clamp(220.0, 280.0).toDouble();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHero(theme, seller, statusText),
            if (data.notice != null) ...[
              const SizedBox(height: 16),
              _buildNotice(theme),
            ],
            const SizedBox(height: 22),
            _buildSectionHeader(
              theme,
              title: 'Performance overview',
              subtitle: 'Monitor revenue, orders, and your active catalog at a glance.',
            ),
            const SizedBox(height: 12),
            _buildHorizontalRail([
              _stat(theme, statCardWidth, 'Orders received', '${data.totalOrders}', 'All-time sub-orders', Icons.inventory_2_rounded),
              _stat(theme, statCardWidth, 'Gross revenue', _money(data.totalRevenue), 'Store earnings processed', Icons.payments_rounded),
              _stat(theme, statCardWidth, 'In progress', '${data.processingOrders}', 'Awaiting fulfillment', Icons.local_shipping_rounded),
              _stat(theme, statCardWidth, 'Live products', '${data.liveProducts}', 'Active catalog items', Icons.storefront_rounded),
            ]),
            const SizedBox(height: 22),
            _buildSectionHeader(
              theme,
              title: 'Cashflow & pipeline',
              subtitle: 'A quick look at what is processing, releasable, or at risk.',
            ),
            const SizedBox(height: 12),
            _buildHorizontalRail([
              _buildPipelineCard(
                theme,
                width: pipelineCardWidth,
                title: 'Ready for release',
                amount: _money(data.completedRevenue),
                count: data.completedOrders,
                total: data.totalOrders,
                icon: Icons.check_circle_rounded,
                color: const Color(0xFF16A34A),
              ),
              _buildPipelineCard(
                theme,
                width: pipelineCardWidth,
                title: 'Processing balance',
                amount: _money(data.processingRevenue),
                count: data.processingOrders,
                total: data.totalOrders,
                icon: Icons.pending_actions_rounded,
                color: const Color(0xFF2563EB),
              ),
              _buildPipelineCard(
                theme,
                width: pipelineCardWidth,
                title: 'Cancelled value',
                amount: _money(data.cancelledRevenue),
                count: data.cancelledOrders,
                total: data.totalOrders,
                icon: Icons.cancel_rounded,
                color: const Color(0xFFDC2626),
              ),
            ]),
            const SizedBox(height: 22),
            _buildSectionHeader(
              theme,
              title: 'Wallet & payouts',
              subtitle: 'Track your seller wallet balance and request admin-reviewed withdrawals.',
            ),
            const SizedBox(height: 12),
            _buildWalletCard(theme),
            const SizedBox(height: 22),
            _buildSectionHeader(
              theme,
              title: 'Recent orders',
              subtitle: 'Fresh seller sub-orders tied to your store.',
            ),
            const SizedBox(height: 12),
            if (data.recentOrders.isEmpty)
              _buildEmptySurface(theme, 'No orders yet. Your newest seller orders will appear here.')
            else
              ...data.recentOrders.map(
                (order) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildOrderCard(theme, order),
                ),
              ),
            const SizedBox(height: 22),
            _buildSectionHeader(
              theme,
              title: 'Store insights',
              subtitle: 'Inventory risks and recent store activity in one place.',
            ),
            const SizedBox(height: 12),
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
                    child: _SellerInsightSegmentButton(
                      label: 'Low Stock Watch',
                      icon: Icons.inventory_2_rounded,
                      active: selectedInsightSection == 0,
                      count: data.lowStockProducts.length,
                      onTap: () => onSelectInsightSection(0),
                    ),
                  ),
                  Expanded(
                    child: _SellerInsightSegmentButton(
                      label: 'Recent Activity',
                      icon: Icons.notifications_active_rounded,
                      active: selectedInsightSection == 1,
                      count: data.notifications.length,
                      onTap: () => onSelectInsightSection(1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (selectedInsightSection == 0)
              _buildLowStockInsight(theme, double.infinity)
            else
              _buildNotificationsInsight(context, theme, double.infinity),
          ],
        );
      },
    );
  }

  Widget _buildWalletCard(ThemeData theme) {
    final hasBalance = data.availableWalletBalance > 0;
    return _panel(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(20),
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
                  child: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFF2563EB)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Wallet balance', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        'Available after deliveries and completed buyer confirmations. Withdrawals are reviewed by admins.',
                        style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E7FF),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Seller wallet',
                    style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFF4338CA), fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                _buildWalletMetric(theme, 'Available balance', _money(data.availableWalletBalance), const Color(0xFF16A34A)),
                _buildWalletMetric(theme, 'Pending withdrawals', _money(data.pendingWalletBalance), const Color(0xFFD97706)),
              ],
            ),
            if (data.lastWalletRequestAt != null) ...[
              const SizedBox(height: 14),
              Text(
                'Last request ${_relative(data.lastWalletRequestAt)}',
                style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: isSubmittingWithdrawal || !hasBalance ? null : onRequestWithdrawal,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                    ),
                    icon: isSubmittingWithdrawal
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.arrow_circle_up_rounded),
                    label: Text(isSubmittingWithdrawal ? 'Submitting Request...' : 'Request Withdrawal'),
                  ),
                ),
              ],
            ),
            if (!hasBalance) ...[
              const SizedBox(height: 10),
              Text(
                'Your available wallet balance is still zero. Completed seller releases will appear here once credited.',
                style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWalletMetric(ThemeData theme, String label, String value, Color color) {
    return Container(
      constraints: const BoxConstraints(minWidth: 220),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelLarge?.copyWith(color: const Color(0xFF64748B), fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(value, style: theme.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }

  Widget _buildHero(ThemeData theme, ZyntraSellerProfile? seller, String statusText) {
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
                child: Text(
                  data.profile.initials,
                  style: theme.textTheme.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Seller dashboard',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      seller?.storeName ?? data.profile.fullName,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'A modern snapshot of your store performance, orders, and operations.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.82),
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
              _buildHeroTag(Icons.verified_rounded, statusText),
              _buildHeroTag(Icons.location_on_rounded, data.profile.primaryLocation ?? 'Location pending'),
              _buildHeroTag(Icons.store_mall_directory_rounded, 'Seller hub'),
              _buildHeroTag(Icons.calendar_month_rounded, data.profile.joinDateLabel),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Wrap(
              spacing: 18,
              runSpacing: 14,
              children: [
                _heroMetric('Revenue', _money(data.totalRevenue)),
                _heroMetric('Products', '${data.liveProducts} live'),
                _heroMetric('Inventory', '${data.totalInventory} units'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotice(ThemeData theme) {
    return _panel(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xFFDBEAFE),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                data.notice!,
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF334155), height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(ThemeData theme, {required String title, required String subtitle}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF6B7280), height: 1.45)),
      ],
    );
  }

  Widget _buildHorizontalRail(List<Widget> children) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var index = 0; index < children.length; index += 1) ...[
            if (index > 0) const SizedBox(width: 14),
            children[index],
          ],
        ],
      ),
    );
  }

  Widget _buildPipelineCard(
    ThemeData theme, {
    required double width,
    required String title,
    required String amount,
    required int count,
    required int total,
    required IconData icon,
    required Color color,
  }) {
    final percent = total == 0 ? 0 : ((count / total) * 100).round();
    return _panel(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: color),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                  child: Text('$percent%', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(amount, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              '$count of ${data.totalOrders} orders in this state',
              style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderCard(ThemeData theme, _SellerOrder order) {
    return _panel(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(18),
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
                      Text(order.reference, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        'Updated ${_relative(order.updatedAt)}',
                        style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _badge(order.status),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF2563EB), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Order value', style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280))),
                        const SizedBox(height: 2),
                        Text(_money(order.totalAmount), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                  Text(_date(order.updatedAt), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLowStockInsight(ThemeData theme, double width) {
    return _panel(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.inventory_2_rounded, color: Color(0xFFDC2626)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('Low stock watch', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Products that may need replenishment soon.',
              style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
            ),
            const SizedBox(height: 16),
            if (data.lowStockProducts.isEmpty)
              Text('No product inventory yet.', style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF6B7280)))
            else
              ...data.lowStockProducts.take(4).map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            Text(_date(item.updatedAt), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280))),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: item.quantity <= 10 ? const Color(0xFFFEE2E2) : const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${item.quantity} pcs',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: item.quantity <= 10 ? const Color(0xFFDC2626) : const Color(0xFF0F172A),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationsInsight(BuildContext context, ThemeData theme, double width) {
    return _panel(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: const Color(0xFFE0E7FF), borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.notifications_active_rounded, color: Color(0xFF4338CA)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('Recent activity', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Latest store alerts and notifications.',
              style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
            ),
            const SizedBox(height: 16),
            if (data.notifications.isEmpty)
              Text('No notifications yet.', style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF6B7280)))
            else
              ...data.notifications.take(4).map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Material(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _showNotificationDetail(context, item),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 4),
                                  Text(
                                    item.message,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF475569), height: 1.4),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(_relative(item.createdAt), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280))),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showNotificationDetail(BuildContext context, _SellerNotification item) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                _date(item.createdAt),
                style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280)),
              ),
              const SizedBox(height: 14),
              Text(
                item.message,
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF334155), height: 1.55),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeroTag(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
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

  Widget _buildEmptySurface(ThemeData theme, String message) {
    return _panel(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF6B7280), height: 1.45)),
      ),
    );
  }
}

class _SellerDashboardData {
  const _SellerDashboardData({required this.profile, required this.notice, required this.totalOrders, required this.totalRevenue, required this.completedOrders, required this.processingOrders, required this.cancelledOrders, required this.completedRevenue, required this.processingRevenue, required this.cancelledRevenue, required this.liveProducts, required this.totalInventory, required this.recentOrders, required this.lowStockProducts, required this.notifications, required this.availableWalletBalance, required this.pendingWalletBalance, required this.lastWalletRequestAt});
  factory _SellerDashboardData.empty({required ZyntraSessionProfile profile, required String notice}) => _SellerDashboardData(profile: profile, notice: notice, totalOrders: 0, totalRevenue: 0, completedOrders: 0, processingOrders: 0, cancelledOrders: 0, completedRevenue: 0, processingRevenue: 0, cancelledRevenue: 0, liveProducts: 0, totalInventory: 0, recentOrders: const [], lowStockProducts: const [], notifications: const [], availableWalletBalance: 0, pendingWalletBalance: 0, lastWalletRequestAt: null);
  final ZyntraSessionProfile profile; final String? notice; final int totalOrders; final double totalRevenue; final int completedOrders; final int processingOrders; final int cancelledOrders; final double completedRevenue; final double processingRevenue; final double cancelledRevenue; final int liveProducts; final int totalInventory; final List<_SellerOrder> recentOrders; final List<_SellerProduct> lowStockProducts; final List<_SellerNotification> notifications; final double availableWalletBalance; final double pendingWalletBalance; final DateTime? lastWalletRequestAt;
}
class _SellerOrder { const _SellerOrder({required this.reference, required this.status, required this.totalAmount, required this.updatedAt}); final String reference; final int status; final double totalAmount; final DateTime? updatedAt; }
class _SellerProduct { const _SellerProduct({required this.name, required this.quantity, required this.status, required this.updatedAt}); final String name; final int quantity; final int status; final DateTime? updatedAt; }
class _SellerNotification { const _SellerNotification({required this.id, required this.title, required this.message, required this.createdAt}); final int id; final String title; final String message; final DateTime? createdAt; }

class _WithdrawalRequestDraft {
  const _WithdrawalRequestDraft({required this.amount, required this.payoutNotes});

  final double amount;
  final String payoutNotes;
}

Future<_WithdrawalRequestDraft?> _showWithdrawalRequestSheet(
  BuildContext context, {
  required double availableBalance,
}) {
  return showModalBottomSheet<_WithdrawalRequestDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (context) => _WithdrawalRequestSheet(availableBalance: availableBalance),
  );
}

class _WithdrawalRequestSheet extends StatefulWidget {
  const _WithdrawalRequestSheet({required this.availableBalance});

  final double availableBalance;

  @override
  State<_WithdrawalRequestSheet> createState() => _WithdrawalRequestSheetState();
}

class _WithdrawalRequestSheetState extends State<_WithdrawalRequestSheet> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    Navigator.of(context).pop(
      _WithdrawalRequestDraft(
        amount: double.parse(_amountController.text.trim()),
        payoutNotes: _notesController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Request withdrawal', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                'Available balance: ${_money(widget.availableBalance)}. Funds are reserved while your request is pending admin review.',
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _sellerDashboardInputDecoration('Withdraw amount').copyWith(prefixText: '₱ '),
                validator: (value) {
                  final parsed = double.tryParse((value ?? '').trim());
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a valid amount.';
                  }
                  if (parsed > widget.availableBalance) {
                    return 'Amount exceeds available balance.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _notesController,
                minLines: 2,
                maxLines: 4,
                decoration: _sellerDashboardInputDecoration('Payout notes').copyWith(
                  hintText: 'Account name, bank/e-wallet, and account number',
                ),
                validator: (value) => (value ?? '').trim().isEmpty ? 'Payout notes are required.' : null,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _submit,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: const Text('Submit request'),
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

InputDecoration _sellerDashboardInputDecoration(String label) => InputDecoration(
      labelText: label,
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
        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.2),
      ),
    );

class _SellerInsightSegmentButton extends StatelessWidget {
  const _SellerInsightSegmentButton({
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

Widget _panel({required double width, required Widget child}) => SizedBox(width: width == double.infinity ? null : width, child: Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28), boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 24, offset: Offset(0, 12))]), child: child));
Widget _heroMetric(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12, fontWeight: FontWeight.w700)), const SizedBox(height: 4), Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))]);
Widget _stat(ThemeData theme, double width, String label, String value, String helper, IconData icon) => _panel(width: width, child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFE0E7FF), borderRadius: BorderRadius.circular(16)), child: Icon(icon, color: const Color(0xFF4338CA))), const SizedBox(height: 16), Text(label, style: theme.textTheme.labelLarge?.copyWith(color: const Color(0xFF6B7280), fontWeight: FontWeight.w700)), const SizedBox(height: 8), Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)), const SizedBox(height: 6), Text(helper, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.4))])));
Widget _badge(int status) { final tone = _statusColor(status); return Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)), child: Text(_orderStatusText(status), style: TextStyle(color: tone, fontWeight: FontWeight.w800, fontSize: 12))); }
List<Map<String, dynamic>> _mapRows(dynamic rows) => rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const [];
int _asInt(Object? value) => value is int ? value : int.tryParse('${value ?? ''}') ?? 0;
double _asDouble(Object? value) => value is num ? value.toDouble() : double.tryParse('${value ?? ''}') ?? 0;
DateTime? _asDateTime(Object? value) => value == null ? null : DateTime.tryParse(value.toString());
bool _isCompleted(int status) => status == 4 || status == 6 || status == 7;
bool _isProcessing(int status) => status == 1 || status == 2 || status == 3;
bool _isCancelled(int status) => status == 5 || status == 8;
String _sellerStatusText(int? status) => switch (status) { 1 => 'Approved', 2 => 'Rejected', 0 => 'Pending', _ => 'Unknown' };
String _orderStatusText(int status) => switch (status) { 1 => 'Order Placed', 2 => 'Preparing', 3 => 'Out for Delivery', 4 => 'Delivered', 5 => 'Cancelled', 6 || 7 => 'Completed', 8 => 'On Hold', _ => 'Unknown' };
Color _statusColor(int status) => switch (status) { 1 => const Color(0xFF64748B), 2 => const Color(0xFF2563EB), 3 => const Color(0xFF0EA5E9), 4 || 6 || 7 => const Color(0xFF16A34A), 5 => const Color(0xFFDC2626), 8 => const Color(0xFFD97706), _ => const Color(0xFF475569) };
String _money(double value) { final fixed = value.toStringAsFixed(2); final parts = fixed.split('.'); final chars = parts.first.split('').reversed.toList(); final buffer = StringBuffer(); for (var i = 0; i < chars.length; i++) { if (i > 0 && i % 3 == 0) buffer.write(','); buffer.write(chars[i]); } return '₱${buffer.toString().split('').reversed.join()}.${parts[1]}'; }
String _date(DateTime? value) => value == null ? '—' : '${_month(value.month)} ${value.day.toString().padLeft(2, '0')}, ${value.year}';
String _relative(DateTime? value) { if (value == null) return 'Just now'; final diff = DateTime.now().difference(value); if (diff.inMinutes < 1) return 'Just now'; if (diff.inHours < 1) return '${diff.inMinutes}m ago'; if (diff.inDays < 1) return '${diff.inHours}h ago'; if (diff.inDays < 7) return '${diff.inDays}d ago'; return _date(value); }
String _month(int month) => const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];
