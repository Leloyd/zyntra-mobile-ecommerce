import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraRiderEarningsPage extends StatefulWidget {
  const ZyntraRiderEarningsPage({super.key});

  @override
  State<ZyntraRiderEarningsPage> createState() => _ZyntraRiderEarningsPageState();
}

class _ZyntraRiderEarningsPageState extends State<ZyntraRiderEarningsPage> {
  _RiderEarningsData? _data;
  bool _loading = true;
  bool _isSubmittingWithdrawal = false;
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

  Future<void> _requestWithdrawal(_RiderEarningsData data) async {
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
        'rider_request_withdrawal',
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
      await _loadData(profile: ZyntraSessionScope.read(context).profile);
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

  Future<_RiderEarningsData> _fetchData(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.rider || (profile?.userId ?? 0) <= 0) {
      return _RiderEarningsData.empty(
        notice: 'Your rider payout dashboard will appear once your approved rider account is ready.',
      );
    }

    try {
      final response = await Supabase.instance.client.rpc('rider_earnings_snapshot');
      if (response is! Map) {
        return _RiderEarningsData.empty(
          profile: profile,
          notice: 'Rider earnings data is unavailable right now.',
        );
      }
      return _RiderEarningsData.fromMap(profile!, Map<String, dynamic>.from(response));
    } on PostgrestException catch (error) {
      return _RiderEarningsData.empty(
        profile: profile,
        notice: error.message.isEmpty ? 'Rider earnings data is unavailable right now.' : error.message,
      );
    } catch (_) {
      return _RiderEarningsData.empty(
        profile: profile,
        notice: 'Rider earnings data is unavailable right now.',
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
                      : _RiderEarningsBody(
                          data: _data ?? _RiderEarningsData.empty(profile: profile),
                          isSubmittingWithdrawal: _isSubmittingWithdrawal,
                          onRequestWithdrawal: () => _requestWithdrawal(_data ?? _RiderEarningsData.empty(profile: profile)),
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

class _RiderEarningsBody extends StatelessWidget {
  const _RiderEarningsBody({
    required this.data,
    required this.isSubmittingWithdrawal,
    required this.onRequestWithdrawal,
  });

  final _RiderEarningsData data;
  final bool isSubmittingWithdrawal;
  final VoidCallback onRequestWithdrawal;

  @override
  Widget build(BuildContext context) {
    final maxWidth = MediaQuery.sizeOf(context).width.clamp(320.0, 1100.0);
    final isTablet = maxWidth >= 760;
    final cardWidth = isTablet
        ? ((maxWidth - 14) / 2).clamp(240.0, 320.0).toDouble()
        : (maxWidth * 0.72).clamp(220.0, 280.0).toDouble();
    final breakdownWidth = isTablet
        ? ((maxWidth - 28) / 3).clamp(240.0, 320.0).toDouble()
        : (maxWidth * 0.84).clamp(250.0, 340.0).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EarningsHero(data: data),
        if (data.notice != null) ...[
          const SizedBox(height: 16),
          _NoticeCard(message: data.notice!),
        ],
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Wallet & payouts',
          subtitle: 'Track your credited rider wallet balance and request admin-reviewed withdrawals.',
        ),
        const SizedBox(height: 12),
        _buildWalletCard(context),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Payout summary',
          subtitle: 'Track completed trips, active deliveries, and your all-time shipping earnings.',
        ),
        const SizedBox(height: 12),
        _HorizontalRail(
          height: 200,
          children: [
            _SummaryCard(
              width: cardWidth,
              label: 'Total Deliveries',
              value: '${data.totalTrips}',
              helper: 'All assignments ever linked to your rider ID',
              icon: Icons.local_shipping_rounded,
              color: const Color(0xFF2563EB),
            ),
            _SummaryCard(
              width: cardWidth,
              label: 'Completed Drops',
              value: '${data.completedTrips}',
              helper: 'Deliveries released to customers',
              icon: Icons.check_circle_rounded,
              color: const Color(0xFF16A34A),
            ),
            _SummaryCard(
              width: cardWidth,
              label: 'Active Trips',
              value: '${data.inTransitTrips}',
              helper: 'Currently claimed or in transit',
              icon: Icons.route_rounded,
              color: const Color(0xFF0891B2),
            ),
            _SummaryCard(
              width: cardWidth,
              label: 'Total Earnings',
              value: _money(data.totalFee),
              helper: 'Shipping fees assigned to you',
              icon: Icons.account_balance_wallet_rounded,
              color: const Color(0xFF7C3AED),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Cashflow breakdown',
          subtitle: 'See which delivery fees are settled, in transit, or still waiting for pickup.',
        ),
        const SizedBox(height: 12),
        _HorizontalRail(
          height: 188,
          children: [
            _BreakdownCard(
              width: breakdownWidth,
              title: 'Completed payouts',
              amount: _money(data.completedFee),
              caption: '${data.completedTrips} drops settled',
              color: const Color(0xFF16A34A),
              background: const Color(0xFFDCFCE7),
            ),
            _BreakdownCard(
              width: breakdownWidth,
              title: 'In-transit earnings',
              amount: _money(data.inTransitFee),
              caption: '${data.inTransitTrips} drops en route',
              color: const Color(0xFF0284C7),
              background: const Color(0xFFE0F2FE),
            ),
            _BreakdownCard(
              width: breakdownWidth,
              title: 'Awaiting pickup',
              amount: _money(data.awaitingFee),
              caption: '${data.awaitingTrips} drops queued',
              color: const Color(0xFFD97706),
              background: const Color(0xFFFEF3C7),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Recent Activity',
          subtitle: 'Latest 10 deliveries impacting your payout.',
        ),
        const SizedBox(height: 12),
        if (data.transactions.isEmpty)
          const _EmptySurface(
            message: 'No payout activity yet. Orders and deliveries that you complete will appear here.',
          )
        else
          ...data.transactions.map(
            (transaction) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _TransactionCard(transaction: transaction),
            ),
          ),
      ],
    );
  }

  Widget _buildWalletCard(BuildContext context) {
    final theme = Theme.of(context);
    final hasBalance = data.availableWalletBalance > 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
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
                      'Available after credited delivery commissions and pending withdrawal reservations. Withdrawals are reviewed by admins.',
                      style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFE0F2FE),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Rider wallet',
                  style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFF0369A1), fontWeight: FontWeight.w800),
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
          SizedBox(
            width: double.infinity,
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
          if (!hasBalance) ...[
            const SizedBox(height: 10),
            Text(
              'Your available wallet balance is still zero. Credited rider commissions will appear here after completed deliveries are released.',
              style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF6B7280), height: 1.45),
            ),
          ],
        ],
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
}

class _RiderEarningsData {
  const _RiderEarningsData({
    this.profile,
    this.notice,
    required this.totalTrips,
    required this.totalFee,
    required this.completedFee,
    required this.inTransitFee,
    required this.awaitingFee,
    required this.completedTrips,
    required this.inTransitTrips,
    required this.awaitingTrips,
    required this.availableWalletBalance,
    required this.pendingWalletBalance,
    required this.lastWalletRequestAt,
    required this.transactions,
  });

  const _RiderEarningsData.empty({
    this.profile,
    this.notice,
  })  : totalTrips = 0,
        totalFee = 0,
        completedFee = 0,
        inTransitFee = 0,
        awaitingFee = 0,
        completedTrips = 0,
        inTransitTrips = 0,
        awaitingTrips = 0,
        availableWalletBalance = 0,
        pendingWalletBalance = 0,
        lastWalletRequestAt = null,
        transactions = const <_RiderPayoutTransaction>[];

  factory _RiderEarningsData.fromMap(ZyntraSessionProfile profile, Map<String, dynamic> map) {
    final transactionRows = map['transactions'] is List ? map['transactions'] as List : const <dynamic>[];
    return _RiderEarningsData(
      profile: profile,
      notice: null,
      totalTrips: _asInt(map['total_trips']),
      totalFee: _asDouble(map['total_fee']),
      completedFee: _asDouble(map['completed_fee']),
      inTransitFee: _asDouble(map['in_transit_fee']),
      awaitingFee: _asDouble(map['awaiting_fee']),
      completedTrips: _asInt(map['completed_trips']),
      inTransitTrips: _asInt(map['in_transit_trips']),
      awaitingTrips: _asInt(map['awaiting_trips']),
      availableWalletBalance: _asDouble(map['available_balance']),
      pendingWalletBalance: _asDouble(map['pending_withdrawals']),
      lastWalletRequestAt: _asDateTime(map['last_requested_at']),
      transactions: transactionRows
          .whereType<Map>()
          .map((row) => _RiderPayoutTransaction.fromMap(Map<String, dynamic>.from(row)))
          .toList(),
    );
  }

  final ZyntraSessionProfile? profile;
  final String? notice;
  final int totalTrips;
  final double totalFee;
  final double completedFee;
  final double inTransitFee;
  final double awaitingFee;
  final int completedTrips;
  final int inTransitTrips;
  final int awaitingTrips;
  final double availableWalletBalance;
  final double pendingWalletBalance;
  final DateTime? lastWalletRequestAt;
  final List<_RiderPayoutTransaction> transactions;
}

class _RiderPayoutTransaction {
  const _RiderPayoutTransaction({
    required this.reference,
    required this.label,
    required this.amount,
    required this.pickupStatus,
    required this.updatedAt,
  });

  factory _RiderPayoutTransaction.fromMap(Map<String, dynamic> map) {
    return _RiderPayoutTransaction(
      reference: _asString(map['reference'], fallback: '—'),
      label: _asString(map['label'], fallback: 'Delivery'),
      amount: _asDouble(map['amount']),
      pickupStatus: _asInt(map['pickup_status']),
      updatedAt: _asDateTime(map['updated_at']),
    );
  }

  final String reference;
  final String label;
  final double amount;
  final int pickupStatus;
  final DateTime? updatedAt;
}

class _EarningsHero extends StatelessWidget {
  const _EarningsHero({required this.data});

  final _RiderEarningsData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1D4ED8), Color(0xFF2563EB), Color(0xFF60A5FA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [BoxShadow(color: Color(0x221D4ED8), blurRadius: 24, offset: Offset(0, 12))],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 720;
          final summary = Column(
            crossAxisAlignment: isNarrow ? CrossAxisAlignment.start : CrossAxisAlignment.end,
            children: [
              Text(
                'Total shipping earnings to date',
                textAlign: isNarrow ? TextAlign.left : TextAlign.right,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _money(data.totalFee),
                textAlign: isNarrow ? TextAlign.left : TextAlign.right,
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  '${data.completedTrips} completed drops',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          );

          final intro = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Delivery earnings overview',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: Colors.white.withValues(alpha: 0.84),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Rider Earnings & Payouts',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Track completed trips, pending drops, and funds waiting to be released.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.86),
                  height: 1.5,
                ),
              ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [intro, const SizedBox(height: 18), summary],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [Expanded(child: intro), const SizedBox(width: 16), summary],
          );
        },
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

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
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
          const SizedBox(height: 18),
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

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.width,
    required this.title,
    required this.amount,
    required this.caption,
    required this.color,
    required this.background,
  });

  final double width;
  final String title;
  final String amount;
  final String caption;
  final Color color;
  final Color background;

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
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  caption,
                  style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(amount, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _TransactionCard extends StatelessWidget {
  const _TransactionCard({required this.transaction});

  final _RiderPayoutTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final palette = _statusPalette(transaction.pickupStatus);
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
                    Text(transaction.reference, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(transaction.label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: palette.background, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  palette.label,
                  style: TextStyle(color: palette.foreground, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              _MetaPill(icon: Icons.payments_rounded, label: _money(transaction.amount)),
              _MetaPill(icon: Icons.schedule_rounded, label: _formatDateTime(transaction.updatedAt)),
            ],
          ),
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
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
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
                decoration: _riderInputDecoration('Withdraw amount').copyWith(prefixText: '₱ '),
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
                decoration: _riderInputDecoration('Payout notes').copyWith(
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

InputDecoration _riderInputDecoration(String label) => InputDecoration(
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

class _StatusPalette {
  const _StatusPalette({required this.label, required this.foreground, required this.background});

  final String label;
  final Color foreground;
  final Color background;
}

_StatusPalette _statusPalette(int status) {
  return switch (status) {
    1 => const _StatusPalette(label: 'Available', foreground: Color(0xFF1D4ED8), background: Color(0xFFDBEAFE)),
    2 => const _StatusPalette(label: 'Claimed', foreground: Color(0xFF0F766E), background: Color(0xFFCCFBF1)),
    3 => const _StatusPalette(label: 'In transit', foreground: Color(0xFFB45309), background: Color(0xFFFEF3C7)),
    4 => const _StatusPalette(label: 'Delivered', foreground: Color(0xFF166534), background: Color(0xFFDCFCE7)),
    _ => const _StatusPalette(label: 'Pending', foreground: Color(0xFF475569), background: Color(0xFFE2E8F0)),
  };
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

String _relative(DateTime? value) {
  if (value == null) {
    return 'Just now';
  }
  final diff = DateTime.now().difference(value);
  if (diff.inMinutes < 1) {
    return 'Just now';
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
  return _formatDateTime(value);
}
