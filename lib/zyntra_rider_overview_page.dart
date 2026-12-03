import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraRiderOverviewPage extends StatefulWidget {
  const ZyntraRiderOverviewPage({super.key});

  @override
  State<ZyntraRiderOverviewPage> createState() => _ZyntraRiderOverviewPageState();
}

class _ZyntraRiderOverviewPageState extends State<ZyntraRiderOverviewPage> {
  _RiderOverviewData? _data;
  bool _loading = true;
  String _sessionKey = '';
  int _orderRevision = -1;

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

  Future<_RiderOverviewData> _fetchData(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.rider || (profile?.userId ?? 0) <= 0) {
      return _RiderOverviewData.empty(
        notice: 'Your rider dashboard will appear once your approved rider account is ready.',
      );
    }

    try {
      final response = await Supabase.instance.client.rpc('rider_dashboard_snapshot');
      if (response is! Map) {
        return _RiderOverviewData.empty(
          notice: 'Rider dashboard data is unavailable right now.',
        );
      }
      return _RiderOverviewData.fromMap(profile!, Map<String, dynamic>.from(response));
    } on PostgrestException catch (error) {
      return _RiderOverviewData.empty(
        profile: profile,
        notice: error.message.isEmpty ? 'Rider dashboard data is unavailable right now.' : error.message,
      );
    } catch (_) {
      return _RiderOverviewData.empty(
        profile: profile,
        notice: 'Rider dashboard data is unavailable right now.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    if (profile == null) {
      return const ColoredBox(color: Color(0xFFF6F8FC), child: Center(child: CircularProgressIndicator()));
    }
    if (profile.role != ZyntraUserRole.rider) {
      return const SizedBox.shrink();
    }

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _loadData(profile: session.profile),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: _loading && _data == null
                      ? const Padding(
                          padding: EdgeInsets.only(top: 80),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      : _RiderOverviewBody(data: _data ?? _RiderOverviewData.empty(profile: profile)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RiderOverviewBody extends StatelessWidget {
  const _RiderOverviewBody({required this.data});

  final _RiderOverviewData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxWidth = MediaQuery.sizeOf(context).width.clamp(320.0, 1100.0);
    final isTablet = maxWidth >= 760;
    final statCardWidth = isTablet
        ? ((maxWidth - 14) / 2).clamp(240.0, 320.0).toDouble()
        : (maxWidth * 0.72).clamp(220.0, 280.0).toDouble();
    final pipelineCardWidth = isTablet
        ? ((maxWidth - 28) / 3).clamp(210.0, 280.0).toDouble()
        : (maxWidth * 0.68).clamp(220.0, 280.0).toDouble();
    final insightCardWidth = isTablet
        ? ((maxWidth - 14) / 2).clamp(260.0, 420.0).toDouble()
        : (maxWidth * 0.86).clamp(260.0, 340.0).toDouble();
    final latestAssignments = data.recentAssignments.take(3).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHero(theme),
        if (data.notice != null) ...[
          const SizedBox(height: 16),
          _NoticeCard(message: data.notice!),
        ],
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Performance overview',
          subtitle: 'Monitor assigned trips, what is waiting, and what is currently moving.',
        ),
        const SizedBox(height: 12),
        _HorizontalRail(
          children: [
            _StatCard(
              width: statCardWidth,
              label: 'Total assignments',
              value: '${data.totalTrips}',
              helper: 'All-time linked drops',
              icon: Icons.map_rounded,
              color: const Color(0xFF2563EB),
            ),
            _StatCard(
              width: statCardWidth,
              label: 'Awaiting pickup',
              value: '${data.awaitingTrips}',
              helper: 'Queue at hub',
              icon: Icons.inventory_2_rounded,
              color: const Color(0xFFF59E0B),
            ),
            _StatCard(
              width: statCardWidth,
              label: 'In transit',
              value: '${data.inTransitTrips}',
              helper: 'Currently on the road',
              icon: Icons.local_shipping_rounded,
              color: const Color(0xFF06B6D4),
            ),
            _StatCard(
              width: statCardWidth,
              label: 'Lifetime earnings',
              value: _money(data.totalFee),
              helper: 'Credited plus projected rider commissions',
              icon: Icons.account_balance_wallet_rounded,
              color: const Color(0xFF16A34A),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Cashflow & pipeline',
          subtitle: 'A quick look at completed payouts, active route value, and pickups still waiting.',
        ),
        const SizedBox(height: 12),
        _HorizontalRail(
          height: 212,
          children: [
            _PipelineCard(
              width: pipelineCardWidth,
              title: 'Completed payouts',
              amount: _money(data.completedFee),
              count: data.completedTrips,
              total: data.totalTrips,
              icon: Icons.check_circle_rounded,
              color: const Color(0xFF16A34A),
            ),
            _PipelineCard(
              width: pipelineCardWidth,
              title: 'In-transit earnings',
              amount: _money(data.inTransitFee),
              count: data.inTransitTrips,
              total: data.totalTrips,
              icon: Icons.route_rounded,
              color: const Color(0xFF2563EB),
            ),
            _PipelineCard(
              width: pipelineCardWidth,
              title: 'Awaiting pickup',
              amount: _money(data.awaitingFee),
              count: data.awaitingTrips,
              total: data.totalTrips,
              icon: Icons.pending_actions_rounded,
              color: const Color(0xFFF59E0B),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Assigned deliveries',
          subtitle: 'Latest assigned drops tied to your rider account.',
        ),
        const SizedBox(height: 12),
        if (latestAssignments.isEmpty)
          const _EmptySurface(message: 'No deliveries assigned yet.')
        else
          ...latestAssignments.map(
            (assignment) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _AssignmentCard(assignment: assignment),
            ),
          ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Pickup spotlight',
          subtitle: 'Available pickups and notifications in one place.',
        ),
        const SizedBox(height: 12),
        _HorizontalRail(
          children: [
            _InsightCard(
              width: insightCardWidth,
              title: 'Available pickups',
              badge: '${data.availablePickups.length}',
              emptyMessage: 'No open pickups are waiting right now.',
              children: data.availablePickups
                  .map(
                    (pickup) => _InsightRow(
                      primary: pickup.storeName,
                      meta: _formatDateTime(pickup.updatedAt),
                      secondary: _money(pickup.commissionAmount),
                    ),
                  )
                  .toList(),
            ),
            _InsightCard(
              width: insightCardWidth,
              title: 'Notifications',
              badge: '${data.notifications.length}',
              emptyMessage: 'No notifications yet.',
              children: data.notifications
                  .map(
                    (note) => _InsightRow(
                      primary: note.title,
                      meta: note.message,
                      secondary: _formatDateTime(note.createdAt),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHero(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E3C72), Color(0xFF2A5298), Color(0xFF60A5FA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [
          BoxShadow(color: Color(0x221E3A8A), blurRadius: 24, offset: Offset(0, 12)),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Delivery ops',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: Colors.white.withValues(alpha: 0.84),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Hi ${data.profile?.fullName ?? 'Rider'}, trips, fees, and payouts in one view',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Track available balance, active projected earnings, and what is already credited.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.86),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _HeroMetric(label: 'Available balance', value: _money(data.availableWalletBalance)),
                    _HeroMetric(label: 'Credited earnings', value: _money(data.completedFee)),
                    _HeroMetric(label: 'Active projected', value: _money(data.activeFee)),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Pending withdrawals: ${_money(data.pendingWalletBalance)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.84),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Container(
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(28),
            ),
            child: const Icon(Icons.two_wheeler_rounded, color: Colors.white, size: 46),
          ),
        ],
      ),
    );
  }
}

class _RiderOverviewData {
  const _RiderOverviewData({
    this.profile,
    this.notice,
    required this.totalTrips,
    required this.totalFee,
    required this.completedTrips,
    required this.awaitingTrips,
    required this.inTransitTrips,
    required this.completedFee,
    required this.awaitingFee,
    required this.inTransitFee,
    required this.activeFee,
    required this.availableWalletBalance,
    required this.pendingWalletBalance,
    required this.recentAssignments,
    required this.availablePickups,
    required this.notifications,
  });

  const _RiderOverviewData.empty({
    this.profile,
    this.notice,
  })  : totalTrips = 0,
        totalFee = 0,
        completedTrips = 0,
        awaitingTrips = 0,
        inTransitTrips = 0,
        completedFee = 0,
        awaitingFee = 0,
        inTransitFee = 0,
        activeFee = 0,
        availableWalletBalance = 0,
        pendingWalletBalance = 0,
        recentAssignments = const <_RiderAssignment>[],
        availablePickups = const <_RiderAvailablePickup>[],
        notifications = const <_RiderNotification>[];

  factory _RiderOverviewData.fromMap(ZyntraSessionProfile profile, Map<String, dynamic> map) {
    final recentRows = map['recent_assignments'] is List ? map['recent_assignments'] as List : const <dynamic>[];
    final pickupRows = map['available_pickups'] is List ? map['available_pickups'] as List : const <dynamic>[];
    final notificationRows = map['notifications'] is List ? map['notifications'] as List : const <dynamic>[];
    return _RiderOverviewData(
      profile: profile,
      notice: null,
      totalTrips: _asInt(map['total_trips']),
      totalFee: _asDouble(map['total_fee']),
      completedTrips: _asInt(map['completed_trips']),
      awaitingTrips: _asInt(map['awaiting_trips']),
      inTransitTrips: _asInt(map['in_transit_trips']),
      completedFee: _asDouble(map['completed_fee']),
      awaitingFee: _asDouble(map['awaiting_fee']),
      inTransitFee: _asDouble(map['in_transit_fee']),
      activeFee: _asDouble(map['active_fee']),
      availableWalletBalance: _asDouble(map['available_balance']),
      pendingWalletBalance: _asDouble(map['pending_withdrawals']),
      recentAssignments: recentRows
          .whereType<Map>()
          .map((row) => _RiderAssignment.fromMap(Map<String, dynamic>.from(row)))
          .toList(),
      availablePickups: pickupRows
          .whereType<Map>()
          .map((row) => _RiderAvailablePickup.fromMap(Map<String, dynamic>.from(row)))
          .toList(),
      notifications: notificationRows
          .whereType<Map>()
          .map((row) => _RiderNotification.fromMap(Map<String, dynamic>.from(row)))
          .toList(),
    );
  }

  final ZyntraSessionProfile? profile;
  final String? notice;
  final int totalTrips;
  final double totalFee;
  final int completedTrips;
  final int awaitingTrips;
  final int inTransitTrips;
  final double completedFee;
  final double awaitingFee;
  final double inTransitFee;
  final double activeFee;
  final double availableWalletBalance;
  final double pendingWalletBalance;
  final List<_RiderAssignment> recentAssignments;
  final List<_RiderAvailablePickup> availablePickups;
  final List<_RiderNotification> notifications;
}

class _RiderAssignment {
  const _RiderAssignment({
    required this.reference,
    required this.storeName,
    required this.totalAmount,
    required this.commissionAmount,
    required this.pickupStatus,
    required this.updatedAt,
  });

  factory _RiderAssignment.fromMap(Map<String, dynamic> map) {
    return _RiderAssignment(
      reference: _asString(map['reference'], fallback: '—'),
      storeName: _asString(map['store_name'], fallback: 'Seller'),
      totalAmount: _asDouble(map['total_amount']),
      commissionAmount: _asDouble(map['commission_amount']),
      pickupStatus: _asInt(map['pickup_status']),
      updatedAt: _asDateTime(map['updated_at']),
    );
  }

  final String reference;
  final String storeName;
  final double totalAmount;
  final double commissionAmount;
  final int pickupStatus;
  final DateTime? updatedAt;
}

class _RiderAvailablePickup {
  const _RiderAvailablePickup({
    required this.reference,
    required this.storeName,
    required this.totalAmount,
    required this.commissionAmount,
    required this.updatedAt,
  });

  factory _RiderAvailablePickup.fromMap(Map<String, dynamic> map) {
    return _RiderAvailablePickup(
      reference: _asString(map['reference'], fallback: '—'),
      storeName: _asString(map['store_name'], fallback: 'Seller'),
      totalAmount: _asDouble(map['total_amount']),
      commissionAmount: _asDouble(map['commission_amount']),
      updatedAt: _asDateTime(map['updated_at']),
    );
  }

  final String reference;
  final String storeName;
  final double totalAmount;
  final double commissionAmount;
  final DateTime? updatedAt;
}

class _RiderNotification {
  const _RiderNotification({
    required this.title,
    required this.message,
    required this.createdAt,
  });

  factory _RiderNotification.fromMap(Map<String, dynamic> map) {
    return _RiderNotification(
      title: _asString(map['title'], fallback: 'Update'),
      message: _asString(map['message'], fallback: 'No details available.'),
      createdAt: _asDateTime(map['created_at']),
    );
  }

  final String title;
  final String message;
  final DateTime? createdAt;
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
        Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
      ],
    );
  }
}

class _HorizontalRail extends StatelessWidget {
  const _HorizontalRail({required this.children, this.height = 192});

  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, index) => children[index],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.width,
    required this.label,
    required this.value,
    required this.helper,
    required this.icon,
    required this.color,
  });

  final double width;
  final String label;
  final String value;
  final String helper;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
            child: Icon(icon, color: color),
          ),
          const Spacer(),
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(helper, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
        ],
      ),
    );
  }
}

class _PipelineCard extends StatelessWidget {
  const _PipelineCard({
    required this.width,
    required this.title,
    required this.amount,
    required this.count,
    required this.total,
    required this.icon,
    required this.color,
  });

  final double width;
  final String title;
  final String amount;
  final int count;
  final int total;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final safeTotal = total <= 0 ? 1 : total;
    final progress = (count / safeTotal).clamp(0.0, 1.0);
    return Container(
      width: width,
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
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: color, size: 22),
              ),
              const Spacer(),
              Text('${(progress * 100).round()}%', style: TextStyle(color: color, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 18),
          Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(amount, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 10,
              value: progress,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
          const SizedBox(height: 8),
          Text('$count of ${total <= 0 ? 0 : total} trips', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
        ],
      ),
    );
  }
}

class _AssignmentCard extends StatelessWidget {
  const _AssignmentCard({required this.assignment});

  final _RiderAssignment assignment;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 16, offset: Offset(0, 8))],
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
                    Text(assignment.reference, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(assignment.storeName, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
                  ],
                ),
              ),
              _PickupStatusPill(status: assignment.pickupStatus),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              _MetaPill(icon: Icons.payments_rounded, label: _money(assignment.commissionAmount)),
              _MetaPill(icon: Icons.schedule_rounded, label: _formatDateTime(assignment.updatedAt)),
            ],
          ),
        ],
      ),
    );
  }
}

class _InsightCard extends StatelessWidget {
  const _InsightCard({
    required this.width,
    required this.title,
    required this.badge,
    required this.emptyMessage,
    required this.children,
  });

  final double width;
  final String title;
  final String badge;
  final String emptyMessage;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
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
            children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(999)),
                child: Text(badge, style: const TextStyle(color: Color(0xFF1D4ED8), fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (children.isEmpty)
            Text(emptyMessage, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)))
          else
            ...children.expand((child) => <Widget>[child, const SizedBox(height: 12)]).toList()..removeLast(),
        ],
      ),
    );
  }
}

class _InsightRow extends StatelessWidget {
  const _InsightRow({required this.primary, required this.meta, required this.secondary});

  final String primary;
  final String meta;
  final String secondary;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                primary,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                meta,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            secondary,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF1D4ED8), fontWeight: FontWeight.w800),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _PickupStatusPill extends StatelessWidget {
  const _PickupStatusPill({required this.status});

  final int status;

  @override
  Widget build(BuildContext context) {
    final palette = switch (status) {
      1 => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE), 'Available'),
      2 => (const Color(0xFF0F766E), const Color(0xFFCCFBF1), 'Claimed'),
      3 => (const Color(0xFFB45309), const Color(0xFFFEF3C7), 'In transit'),
      4 => (const Color(0xFF166534), const Color(0xFFDCFCE7), 'Delivered'),
      _ => (const Color(0xFF475569), const Color(0xFFE2E8F0), 'Pending'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: palette.$2, borderRadius: BorderRadius.circular(999)),
      child: Text(palette.$3, style: TextStyle(color: palette.$1, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(18),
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

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF2563EB)),
          const SizedBox(width: 8),
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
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

class _EmptySurface extends StatelessWidget {
  const _EmptySurface({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 16, offset: Offset(0, 8))],
      ),
      child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
    );
  }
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

String _asString(Object? value, {String fallback = ''}) {
  final text = (value ?? '').toString().trim();
  return text.isEmpty ? fallback : text;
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

String _formatDateTime(DateTime? value) {
  if (value == null) {
    return '—';
  }
  const months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hour = value.hour == 0 ? 12 : value.hour > 12 ? value.hour - 12 : value.hour;
  final minute = value.minute.toString().padLeft(2, '0');
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '${months[value.month - 1]} ${value.day}, ${value.year} · $hour:$minute $suffix';
}
