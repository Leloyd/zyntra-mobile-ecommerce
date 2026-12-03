import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_rider_conversation_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraRiderDashboardPage extends StatefulWidget {
  const ZyntraRiderDashboardPage({
    super.key,
    this.title = 'Assigned Deliveries',
    this.subtitle = 'Claim new pickups, manage your route, and mark deliveries as complete.',
    this.prioritizeMine = false,
  });

  final String title;
  final String subtitle;
  final bool prioritizeMine;

  @override
  State<ZyntraRiderDashboardPage> createState() => _ZyntraRiderDashboardPageState();
}

class _ZyntraRiderDashboardPageState extends State<ZyntraRiderDashboardPage> {
  _RiderDashboardData? _data;
  bool _loading = true;
  late int _selectedSection;
  String _sessionKey = '';
  int _orderRevision = -1;
  final Set<int> _busyPickupIds = <int>{};

  @override
  void initState() {
    super.initState();
    _selectedSection = widget.prioritizeMine ? 1 : 0;
  }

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

  Future<_RiderDashboardData> _fetchData(ZyntraSessionProfile? profile) async {
    if (profile?.role != ZyntraUserRole.rider || (profile?.userId ?? 0) <= 0) {
      return const _RiderDashboardData(
        notice: 'Rider tools are available once you sign in with an approved rider account.',
        availablePickups: <_RiderPickup>[],
        myAssignments: <_RiderPickup>[],
        availableWalletBalance: 0,
        creditedEarnings: 0,
        activeProjectedEarnings: 0,
        projectedTotalEarnings: 0,
      );
    }

    final client = Supabase.instance.client;
    try {
      final responses = await Future.wait<dynamic>([
        client.rpc('rider_get_pickups', params: {'p_scope': 'available'}),
        client.rpc('rider_get_pickups', params: {'p_scope': 'mine'}),
        client.rpc('rider_earnings_snapshot'),
      ]);
      final earnings = responses[2] is Map<String, dynamic>
          ? responses[2] as Map<String, dynamic>
          : responses[2] is Map
              ? Map<String, dynamic>.from(responses[2] as Map)
              : const <String, dynamic>{};
      return _RiderDashboardData(
        notice: null,
        availablePickups: _mapPickupList(responses[0]),
        myAssignments: _mapPickupList(responses[1]),
        availableWalletBalance: _asDouble(earnings['available_balance']),
        creditedEarnings: _asDouble(earnings['completed_fee']),
        activeProjectedEarnings: _asDouble(earnings['active_fee']),
        projectedTotalEarnings: _asDouble(earnings['total_fee']),
      );
    } on PostgrestException catch (error) {
      return _RiderDashboardData(
        notice: error.message.isEmpty ? 'Rider deliveries are unavailable right now.' : error.message,
        availablePickups: const <_RiderPickup>[],
        myAssignments: const <_RiderPickup>[],
        availableWalletBalance: 0,
        creditedEarnings: 0,
        activeProjectedEarnings: 0,
        projectedTotalEarnings: 0,
      );
    } catch (_) {
      return const _RiderDashboardData(
        notice: 'Rider deliveries are unavailable right now.',
        availablePickups: <_RiderPickup>[],
        myAssignments: <_RiderPickup>[],
        availableWalletBalance: 0,
        creditedEarnings: 0,
        activeProjectedEarnings: 0,
        projectedTotalEarnings: 0,
      );
    }
  }

  List<_RiderPickup> _mapPickupList(dynamic response) {
    final list = response is List ? response : const <dynamic>[];
    return list
        .whereType<Map>()
        .map((row) => _RiderPickup.fromMap(Map<String, dynamic>.from(row)))
        .toList();
  }

  Future<_RiderPickupDetail?> _fetchPickupDetail(int suborderId) async {
    final response = await Supabase.instance.client.rpc(
      'rider_get_pickup_detail',
      params: {'p_suborder_id': suborderId},
    );
    if (response is! Map) {
      return null;
    }
    final detail = await _RiderPickupDetail.fromMap(Map<String, dynamic>.from(response));
    return detail;
  }

  Future<void> _confirmClaim(_RiderPickup pickup) async {
    if (_busyPickupIds.contains(pickup.suborderId)) {
      return;
    }

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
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
                'Claim this pickup?',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                'You are about to claim this sub-order for delivery.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
              ),
              const SizedBox(height: 18),
              _RiderInfoCard(
                title: 'Pickup Summary',
                icon: Icons.local_shipping_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _DetailRow(label: 'Order', value: pickup.orderReference),
                    const SizedBox(height: 8),
                    _DetailRow(label: 'Sub-order', value: pickup.subReference),
                    const SizedBox(height: 8),
                    _DetailRow(label: 'Seller', value: pickup.sellerStore),
                    const SizedBox(height: 8),
                    _DetailRow(label: 'Buyer', value: pickup.buyerName),
                    const SizedBox(height: 8),
                    _DetailRow(label: 'Buyer Contact', value: pickup.buyerPhone.isEmpty ? '—' : pickup.buyerPhone),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                      ),
                      child: const Text('Confirm Claim'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    await _withPickupBusy(pickup.suborderId, () async {
      try {
        await Supabase.instance.client.rpc(
          'rider_claim_pickup_assignment',
          params: {'p_suborder_id': pickup.suborderId},
        );
        if (!mounted) {
          return;
        }
        await _loadData(profile: ZyntraSessionScope.read(context).profile);
        if (!mounted) {
          return;
        }
        ZyntraSessionScope.read(context).notifyOrdersChanged();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pickup ${pickup.subReference} is now assigned to you.')),
        );
      } on PostgrestException catch (error) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to claim pickup right now.' : error.message)),
        );
      } catch (_) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to claim pickup right now.')),
        );
      }
    });
  }

  Future<void> _openBuyerConversation({
    required int riderUserId,
    required _RiderPickup pickup,
  }) async {
    final buyerUserId = pickup.buyerId ?? 0;
    final messenger = ScaffoldMessenger.maybeOf(context);

    if (riderUserId <= 0 || buyerUserId <= 0) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Buyer messaging is unavailable for this assignment right now.')),
        );
      }
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ZyntraRiderConversationPage(
          riderUserId: riderUserId,
          buyerUserId: buyerUserId,
          buyerName: pickup.buyerName,
          buyerPhone: pickup.buyerPhone,
          orderId: pickup.orderId,
          orderReference: pickup.orderReference,
        ),
      ),
    );
  }

  Future<_RiderPickupDetail?> _uploadDeliveryProof({
    required int riderUserId,
    required _RiderPickup pickup,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowMultiple: false,
      withData: true,
      allowedExtensions: const <String>['jpg', 'jpeg', 'png', 'webp'],
    );

    if (result == null || result.files.isEmpty) {
      return null;
    }

    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to read the selected proof photo.')),
        );
      }
      return null;
    }

    final extension = _extensionFromFileName(file.name, fallback: file.extension);
    final safeFileName = _sanitizeStorageFileName(file.name, fallbackExtension: extension);
    final objectPath = 'delivery_proofs/$riderUserId/${pickup.suborderId}/${DateTime.now().microsecondsSinceEpoch}_$safeFileName';
    final client = Supabase.instance.client;
    var objectUploaded = false;

    try {
      await client.storage.from('zyntra-uploads').uploadBinary(
            objectPath,
            bytes,
            fileOptions: FileOptions(
              upsert: false,
              contentType: _mimeTypeForExtension(extension),
            ),
          );
      objectUploaded = true;

      final response = await client.rpc(
        'rider_save_delivery_proof',
        params: {
          'p_suborder_id': pickup.suborderId,
          'p_image_path': objectPath,
        },
      );

      if (response is! Map) {
        throw StateError('Unexpected delivery proof response.');
      }

      final updatedDetail = await _RiderPickupDetail.fromMap(Map<String, dynamic>.from(response));
      if (mounted && messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Delivery proof saved.')),
        );
      }
      return updatedDetail;
    } on StorageException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to upload proof photo right now.' : error.message)),
        );
      }
    } on PostgrestException catch (error) {
      if (objectUploaded) {
        try {
          await client.storage.from('zyntra-uploads').remove(<String>[objectPath]);
        } catch (_) {}
      }
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to save proof photo right now.' : error.message)),
        );
      }
    } catch (_) {
      if (objectUploaded) {
        try {
          await client.storage.from('zyntra-uploads').remove(<String>[objectPath]);
        } catch (_) {}
      }
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to save proof photo right now.')),
        );
      }
    }

    return null;
  }

  Future<void> _openPickupDetail(_RiderPickup pickup) async {
    if (_busyPickupIds.contains(pickup.suborderId)) {
      return;
    }

    final profile = ZyntraSessionScope.read(context).profile;
    await _withPickupBusy(pickup.suborderId, () async {
      try {
        final detail = await _fetchPickupDetail(pickup.suborderId);
        if (!mounted || detail == null) {
          return;
        }
        final nextStatus = await showModalBottomSheet<int>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          builder: (context) => _RiderPickupDetailSheet(
            detail: detail,
            onMessageBuyer: profile?.role == ZyntraUserRole.rider &&
                    (profile?.userId ?? 0) > 0 &&
                    (detail.pickup.buyerId ?? 0) > 0
                ? () => _openBuyerConversation(
                      riderUserId: profile!.userId,
                      pickup: detail.pickup,
                    )
                : null,
            onUploadProof: profile?.role == ZyntraUserRole.rider && (profile?.userId ?? 0) > 0
                ? () => _uploadDeliveryProof(
                      riderUserId: profile!.userId,
                      pickup: detail.pickup,
                    )
                : null,
          ),
        );
        if (nextStatus != null && mounted) {
          await _updatePickupStatus(pickup.suborderId, nextStatus);
        }
      } on PostgrestException catch (error) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to load pickup details right now.' : error.message)),
        );
      } catch (_) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to load pickup details right now.')),
        );
      }
    });
  }

  Future<void> _updatePickupStatus(int suborderId, int status) async {
    await _withPickupBusy(suborderId, () async {
      try {
        await Supabase.instance.client.rpc(
          'rider_update_pickup_status',
          params: {'p_suborder_id': suborderId, 'p_status': status},
        );
        if (!mounted) {
          return;
        }
        await _loadData(profile: ZyntraSessionScope.read(context).profile);
        if (!mounted) {
          return;
        }
        ZyntraSessionScope.read(context).notifyOrdersChanged();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(status == 4 ? 'Delivery marked as completed.' : 'Pickup marked out for delivery.')),
        );
      } on PostgrestException catch (error) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to update pickup right now.' : error.message)),
        );
      } catch (_) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to update pickup right now.')),
        );
      }
    });
  }

  Future<void> _withPickupBusy(int suborderId, Future<void> Function() action) async {
    if (mounted) {
      setState(() {
        _busyPickupIds.add(suborderId);
      });
    }
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() {
          _busyPickupIds.remove(suborderId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    final data = _data;
    final availablePickups = data?.availablePickups ?? const <_RiderPickup>[];
    final myAssignments = data?.myAssignments ?? const <_RiderPickup>[];
    final deliveredCount = myAssignments.where((pickup) => pickup.pickupStatus == 4).length;
    final showingAssignments = _selectedSection == 1;
    final selectedTitle = showingAssignments ? 'My Assignments' : 'Available Pickups';
    final selectedSubtitle = showingAssignments ? 'Pickups you claimed' : 'Ready for claiming';
    final selectedCount = showingAssignments ? myAssignments.length : availablePickups.length;
    final selectedColor = showingAssignments ? const Color(0xFF16A34A) : const Color(0xFF2563EB);
    final selectedPickups = showingAssignments ? myAssignments : availablePickups;
    final selectedEmptyTitle = showingAssignments ? 'No claimed assignments yet' : 'No pickups available right now';
    final selectedEmptySubtitle = showingAssignments
        ? 'Pickups you claim will appear here so you can keep delivery progress updated.'
        : 'New seller hand-offs will show up here as soon as they are ready for claiming.';

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _loadData(profile: session.profile),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1E3C72), Color(0xFF2A5298), Color(0xFF60A5FA)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: const [BoxShadow(color: Color(0x221E3A8A), blurRadius: 24, offset: Offset(0, 12))],
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 720;
                    final riderSummary = Column(
                      crossAxisAlignment: compact ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Active Rider',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          profile?.fullName ?? 'Rider',
                          textAlign: compact ? TextAlign.start : TextAlign.end,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: compact ? WrapAlignment.start : WrapAlignment.end,
                          children: [
                            _HeroPill(
                              label: '${_money(data?.availableWalletBalance ?? 0)} Available Balance',
                              backgroundColor: const Color(0xFF16A34A),
                              foregroundColor: Colors.white,
                            ),
                            _HeroPill(
                              label: '${_money(data?.creditedEarnings ?? 0)} Credited Earnings',
                              backgroundColor: const Color(0xFF0EA5E9),
                              foregroundColor: Colors.white,
                            ),
                            _HeroPill(
                              label: '${_money(data?.activeProjectedEarnings ?? 0)} Active Projected',
                              backgroundColor: const Color(0xFFFCD34D),
                              foregroundColor: const Color(0xFF854D0E),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Projected total earnings: ${_money(data?.projectedTotalEarnings ?? 0)}',
                          textAlign: compact ? TextAlign.start : TextAlign.end,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Colors.white.withValues(alpha: 0.82),
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (compact)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.two_wheeler_rounded, color: Colors.white),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Rider Control Center',
                                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                                color: Colors.white.withValues(alpha: 0.82),
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          widget.title,
                                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          widget.subtitle,
                                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                                color: Colors.white.withValues(alpha: 0.88),
                                                height: 1.45,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              riderSummary,
                            ],
                          )
                        else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.two_wheeler_rounded, color: Colors.white),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Rider Control Center',
                                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                                  color: Colors.white.withValues(alpha: 0.82),
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            widget.title,
                                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            widget.subtitle,
                                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                                  color: Colors.white.withValues(alpha: 0.88),
                                                  height: 1.45,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 18),
                              Flexible(child: riderSummary),
                            ],
                          ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _MetricChip(label: 'Available Pickups', value: '${availablePickups.length}'),
                            _MetricChip(label: 'Assignments', value: '${myAssignments.length}'),
                            _MetricChip(label: 'Delivered', value: '$deliveredCount'),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (data?.notice case final notice?) ...[
                const SizedBox(height: 14),
                _NoticeCard(message: notice),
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
                      child: _RiderDashboardSegmentButton(
                        label: 'Available Pickups',
                        icon: Icons.inventory_2_rounded,
                        active: _selectedSection == 0,
                        count: availablePickups.length,
                        onTap: () {
                          if (_selectedSection == 0) {
                            return;
                          }
                          setState(() {
                            _selectedSection = 0;
                          });
                        },
                      ),
                    ),
                    Expanded(
                      child: _RiderDashboardSegmentButton(
                        label: 'My Assignments',
                        icon: Icons.assignment_turned_in_rounded,
                        active: _selectedSection == 1,
                        count: myAssignments.length,
                        onTap: () {
                          if (_selectedSection == 1) {
                            return;
                          }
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
              else
                _RiderPickupSection(
                  title: selectedTitle,
                  subtitle: selectedSubtitle,
                  count: selectedCount,
                  countColor: selectedColor,
                  pickups: selectedPickups,
                  busyPickupIds: _busyPickupIds,
                  emptyTitle: selectedEmptyTitle,
                  emptySubtitle: selectedEmptySubtitle,
                  onOpen: _openPickupDetail,
                  onClaim: _confirmClaim,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RiderDashboardData {
  const _RiderDashboardData({
    required this.notice,
    required this.availablePickups,
    required this.myAssignments,
    required this.availableWalletBalance,
    required this.creditedEarnings,
    required this.activeProjectedEarnings,
    required this.projectedTotalEarnings,
  });

  final String? notice;
  final List<_RiderPickup> availablePickups;
  final List<_RiderPickup> myAssignments;
  final double availableWalletBalance;
  final double creditedEarnings;
  final double activeProjectedEarnings;
  final double projectedTotalEarnings;
}

class _RiderPickup {
  const _RiderPickup({
    required this.suborderId,
    required this.orderId,
    required this.orderReference,
    required this.subReference,
    required this.status,
    required this.pickupStatus,
    required this.pickupRiderId,
    required this.pickupClaimedAt,
    required this.pickupCompletedAt,
    required this.orderCreatedAt,
    required this.updatedAt,
    required this.sellerName,
    required this.sellerStore,
    required this.sellerLocation,
    required this.buyerId,
    required this.buyerName,
    required this.buyerPhone,
    required this.subtotal,
    required this.shippingFee,
    required this.taxAmount,
    required this.totalAmount,
    required this.displayCommission,
    required this.commissionLabel,
  });

  factory _RiderPickup.fromMap(Map<String, dynamic> map) {
    return _RiderPickup(
      suborderId: _asInt(map['suborder_id']),
      orderId: _asInt(map['order_id']),
      orderReference: _asString(map['order_reference'], fallback: '—'),
      subReference: _asString(map['sub_reference'], fallback: '—'),
      status: _asInt(map['status']),
      pickupStatus: _asInt(map['pickup_status']),
      pickupRiderId: _nullableInt(map['pickup_rider_id']),
      pickupClaimedAt: _asDateTime(map['pickup_claimed_at']),
      pickupCompletedAt: _asDateTime(map['pickup_completed_at']),
      orderCreatedAt: _asDateTime(map['order_created_at']),
      updatedAt: _asDateTime(map['updated_at']),
      sellerName: _asString(map['seller_name'], fallback: 'Seller'),
      sellerStore: _asString(map['seller_store'], fallback: 'Seller'),
      sellerLocation: _asString(map['seller_location']),
      buyerId: _nullableInt(map['buyer_id']),
      buyerName: _asString(map['buyer_name'], fallback: 'Buyer'),
      buyerPhone: _asString(map['buyer_phone']),
      subtotal: _asDouble(map['subtotal']),
      shippingFee: _asDouble(map['shipping_fee']),
      taxAmount: _asDouble(map['tax_amount']),
      totalAmount: _asDouble(map['total_amount']),
      displayCommission: _asDouble(map['display_commission']),
      commissionLabel: _asString(map['commission_label'], fallback: 'Projected commission'),
    );
  }

  final int suborderId;
  final int orderId;
  final String orderReference;
  final String subReference;
  final int status;
  final int pickupStatus;
  final int? pickupRiderId;
  final DateTime? pickupClaimedAt;
  final DateTime? pickupCompletedAt;
  final DateTime? orderCreatedAt;
  final DateTime? updatedAt;
  final String sellerName;
  final String sellerStore;
  final String sellerLocation;
  final int? buyerId;
  final String buyerName;
  final String buyerPhone;
  final double subtotal;
  final double shippingFee;
  final double taxAmount;
  final double totalAmount;
  final double displayCommission;
  final String commissionLabel;

  bool get isAvailable => pickupStatus == 1 && pickupRiderId == null;
}

class _RiderPickupDetail {
  const _RiderPickupDetail({
    required this.pickup,
    required this.buyerAddress,
    required this.deliveryProofCount,
    required this.deliveryProofImageUrl,
    required this.deliveryProofCapturedAt,
    required this.items,
  });

  static Future<_RiderPickupDetail> fromMap(Map<String, dynamic> map) async {
    final pickup = _RiderPickup.fromMap(map);
    final deliveryProofImageUrl = await ZyntraMediaResolver.resolveDeliveryProofForDisplay(map['delivery_proof_image']);
    final itemRows = map['items'] is List ? map['items'] as List : const <dynamic>[];
    final items = <_RiderPickupItem>[];
    for (final row in itemRows.whereType<Map>()) {
      items.add(await _RiderPickupItem.fromMap(Map<String, dynamic>.from(row)));
    }
    return _RiderPickupDetail(
      pickup: pickup,
      buyerAddress: _asString(map['buyer_address']),
      deliveryProofCount: _asInt(map['delivery_proof_count']),
      deliveryProofImageUrl: deliveryProofImageUrl,
      deliveryProofCapturedAt: _asDateTime(map['delivery_proof_captured_at']),
      items: items,
    );
  }

  final _RiderPickup pickup;
  final String buyerAddress;
  final int deliveryProofCount;
  final String? deliveryProofImageUrl;
  final DateTime? deliveryProofCapturedAt;
  final List<_RiderPickupItem> items;
}

class _RiderPickupItem {
  const _RiderPickupItem({
    required this.orderItemId,
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
    required this.imageUrl,
  });

  static Future<_RiderPickupItem> fromMap(Map<String, dynamic> map) async {
    final imageUrl = await ZyntraMediaResolver.resolveProductAttachmentForDisplay(map['product_image']);
    return _RiderPickupItem(
      orderItemId: _asInt(map['order_items_id']),
      productId: _asInt(map['product_id']),
      productName: _asString(map['product_name'], fallback: 'Unnamed product'),
      quantity: _asInt(map['quantity']),
      unitPrice: _asDouble(map['unit_price']),
      lineTotal: _asDouble(map['line_total']),
      imageUrl: imageUrl,
    );
  }

  final int orderItemId;
  final int productId;
  final String productName;
  final int quantity;
  final double unitPrice;
  final double lineTotal;
  final String? imageUrl;
}

class _RiderPickupSection extends StatelessWidget {
  const _RiderPickupSection({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.countColor,
    required this.pickups,
    required this.busyPickupIds,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.onOpen,
    required this.onClaim,
  });

  final String title;
  final String subtitle;
  final int count;
  final Color countColor;
  final List<_RiderPickup> pickups;
  final Set<int> busyPickupIds;
  final String emptyTitle;
  final String emptySubtitle;
  final ValueChanged<_RiderPickup> onOpen;
  final ValueChanged<_RiderPickup> onClaim;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: countColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(color: countColor, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (pickups.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.inbox_outlined, size: 34, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 12),
                  Text(emptyTitle, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text(
                    emptySubtitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                  ),
                ],
              ),
            )
          else
            ...pickups.map(
              (pickup) => _RiderPickupCard(
                pickup: pickup,
                busy: busyPickupIds.contains(pickup.suborderId),
                onOpen: () => onOpen(pickup),
                onClaim: pickup.isAvailable ? () => onClaim(pickup) : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _RiderPickupCard extends StatelessWidget {
  const _RiderPickupCard({
    required this.pickup,
    required this.busy,
    required this.onOpen,
    required this.onClaim,
  });

  final _RiderPickup pickup;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback? onClaim;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: pickup.isAvailable ? onClaim : onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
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
                      Text('Order ${pickup.orderReference}', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text('Sub-order ${pickup.subReference}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                    ],
                  ),
                ),
                _PickupStatusPill(pickupStatus: pickup.pickupStatus),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              children: [
                _InlineInfo(label: 'Seller', value: pickup.sellerStore),
                _InlineInfo(label: 'Buyer', value: pickup.buyerName),
                _InlineInfo(label: 'Pickup total', value: _money(pickup.totalAmount)),
                _InlineInfo(label: pickup.commissionLabel, value: _money(pickup.displayCommission)),
                if (pickup.sellerLocation.isNotEmpty) _InlineInfo(label: 'Location', value: pickup.sellerLocation),
                _InlineInfo(label: 'Updated', value: _formatDateTime(pickup.updatedAt)),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                if (pickup.isAvailable) ...[
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy ? null : onClaim,
                      icon: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.add_task_rounded),
                      label: Text(busy ? 'Claiming...' : 'Claim Pickup'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ] else ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : onOpen,
                      icon: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.visibility_outlined),
                      label: const Text('View Details'),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy ? null : onOpen,
                      icon: const Icon(Icons.route_rounded),
                      label: Text(_cardActionLabel(pickup.pickupStatus)),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 2),
          ],
        ),
      ),
    );
  }

  String _cardActionLabel(int pickupStatus) {
    return switch (pickupStatus) {
      2 => 'Start Route',
      3 => 'Complete Dropoff',
      4 => 'Delivered',
      _ => 'Manage Pickup',
    };
  }
}

class _RiderPickupDetailSheet extends StatefulWidget {
  const _RiderPickupDetailSheet({
    required this.detail,
    this.onMessageBuyer,
    this.onUploadProof,
  });

  final _RiderPickupDetail detail;
  final Future<void> Function()? onMessageBuyer;
  final Future<_RiderPickupDetail?> Function()? onUploadProof;

  @override
  State<_RiderPickupDetailSheet> createState() => _RiderPickupDetailSheetState();
}

class _RiderPickupDetailSheetState extends State<_RiderPickupDetailSheet> {
  late _RiderPickupDetail _detail;
  bool _uploadingProof = false;

  @override
  void initState() {
    super.initState();
    _detail = widget.detail;
  }

  Future<void> _handleUploadProof() async {
    final callback = widget.onUploadProof;
    if (callback == null || _uploadingProof) {
      return;
    }

    setState(() {
      _uploadingProof = true;
    });

    try {
      final updated = await callback();
      if (!mounted || updated == null) {
        return;
      }
      setState(() {
        _detail = updated;
      });
    } finally {
      if (mounted) {
        setState(() {
          _uploadingProof = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final pickup = detail.pickup;
    final proofImageUrl = detail.deliveryProofImageUrl;
    final hasProofImage = proofImageUrl != null && proofImageUrl.isNotEmpty;
    final canUploadProof = widget.onUploadProof != null && pickup.pickupStatus >= 2 && pickup.pickupStatus <= 3;
    final canMarkDelivered = pickup.pickupStatus == 3 && detail.deliveryProofCount > 0;
    final showProofCard = canUploadProof || detail.deliveryProofCount > 0;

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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Order ${pickup.orderReference}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('Sub-order ${pickup.subReference}', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B))),
                  ],
                ),
              ),
              _PickupStatusPill(pickupStatus: pickup.pickupStatus),
            ],
          ),
          const SizedBox(height: 16),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                _RiderInfoCard(
                  title: 'Route Snapshot',
                  icon: Icons.route_outlined,
                  child: Column(
                    children: [
                      _DetailRow(label: 'Seller', value: pickup.sellerStore),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Seller Location', value: pickup.sellerLocation.isEmpty ? '—' : pickup.sellerLocation),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Buyer', value: pickup.buyerName),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Buyer Contact', value: pickup.buyerPhone.isEmpty ? '—' : pickup.buyerPhone),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Buyer Address', value: detail.buyerAddress.isEmpty ? 'No address on file' : detail.buyerAddress),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _RiderInfoCard(
                  title: 'Pickup Payment',
                  icon: Icons.payments_outlined,
                  child: Column(
                    children: [
                      _DetailRow(label: 'Item Subtotal', value: _money(pickup.subtotal)),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Shipping Fee', value: pickup.shippingFee == 0 ? 'Free' : _money(pickup.shippingFee)),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Convenience Fee', value: _money(pickup.taxAmount)),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'Pickup Total', value: _money(pickup.totalAmount)),
                      const SizedBox(height: 8),
                      _DetailRow(label: pickup.commissionLabel, value: _money(pickup.displayCommission)),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _RiderInfoCard(
                  title: 'Pickup Items',
                  icon: Icons.inventory_2_outlined,
                  child: detail.items.isEmpty
                      ? Text('No items were found for this pickup.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)))
                      : Column(
                          children: detail.items
                              .expand((item) => <Widget>[
                                    _RiderPickupItemTile(item: item),
                                    const SizedBox(height: 12),
                                  ])
                              .toList()
                            ..removeLast(),
                        ),
                ),
                const SizedBox(height: 12),
                _RiderInfoCard(
                  title: 'Timeline',
                  icon: Icons.timeline_rounded,
                  child: _PickupTimeline(pickupStatus: pickup.pickupStatus),
                ),
                if (showProofCard) ...[
                  const SizedBox(height: 12),
                  _RiderInfoCard(
                    title: 'Delivery Proof',
                    icon: Icons.photo_camera_back_outlined,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          detail.deliveryProofCount > 0
                              ? 'Upload another proof photo if you need to refresh the latest delivery confirmation.'
                              : 'Upload a delivery proof photo before marking this order as delivered.',
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                        ),
                        if (hasProofImage) ...[
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: AspectRatio(
                              aspectRatio: 4 / 3,
                              child: Image.network(
                                proofImageUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) => Container(
                                  color: const Color(0xFFEFF6FF),
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.broken_image_outlined, color: Color(0xFF2563EB), size: 32),
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (detail.deliveryProofCount > 0) ...[
                          const SizedBox(height: 12),
                          _InlineInfo(label: 'Proof photos saved', value: '${detail.deliveryProofCount}'),
                          if (detail.deliveryProofCapturedAt != null) ...[
                            const SizedBox(height: 6),
                            _InlineInfo(label: 'Latest proof captured', value: _formatDateTime(detail.deliveryProofCapturedAt)),
                          ],
                        ],
                        if (canUploadProof) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _uploadingProof ? null : _handleUploadProof,
                              icon: _uploadingProof
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.upload_file_rounded),
                              label: Text(_uploadingProof
                                  ? 'Saving Proof...'
                                  : detail.deliveryProofCount > 0
                                      ? 'Upload Another Proof'
                                      : 'Upload Proof Photo'),
                              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                _RiderInfoCard(
                  title: 'Need Help?',
                  icon: Icons.chat_bubble_outline_rounded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Message the buyer about this delivery.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: widget.onMessageBuyer == null ? null : () => widget.onMessageBuyer!.call(),
                          icon: const Icon(Icons.chat_bubble_outline_rounded),
                          label: const Text('Message Buyer'),
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (pickup.pickupStatus == 2) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(3),
                icon: const Icon(Icons.route_rounded),
                label: const Text('Out for Delivery'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
              ),
            ),
          ] else if (pickup.pickupStatus == 3) ...[
            if (!canMarkDelivered) ...[
              const SizedBox(height: 4),
              const _NoticeCard(message: 'Upload a delivery proof photo before marking this order as delivered.'),
              const SizedBox(height: 12),
            ],
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: canMarkDelivered ? () => Navigator.of(context).pop(4) : null,
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: const Text('Mark Delivered'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RiderPickupItemTile extends StatelessWidget {
  const _RiderPickupItemTile({required this.item});

  final _RiderPickupItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: 72,
            height: 72,
            color: const Color(0xFFEFF6FF),
            child: item.imageUrl == null || item.imageUrl!.isEmpty
                ? const Icon(Icons.inventory_2_rounded, color: Color(0xFF2563EB))
                : Image.network(
                    item.imageUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => const Icon(Icons.inventory_2_rounded, color: Color(0xFF2563EB)),
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.productName, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  Text('Qty ${item.quantity}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                  Text(_money(item.unitPrice), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B))),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(_money(item.lineTotal), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: const Color(0xFF1D4ED8))),
      ],
    );
  }
}

class _PickupTimeline extends StatelessWidget {
  const _PickupTimeline({required this.pickupStatus});

  final int pickupStatus;

  @override
  Widget build(BuildContext context) {
    const labels = <String>['Available', 'Claimed', 'Out for Delivery', 'Delivered'];
    const descriptions = <String>[
      'This pickup is ready for a rider to claim.',
      'You claimed the pickup and can head to the seller.',
      'The order is on the way to the buyer.',
      'The order was handed off to the buyer successfully.',
    ];

    return Column(
      children: List.generate(labels.length, (index) {
        final stage = index + 1;
        final complete = pickupStatus > stage;
        final active = pickupStatus == stage;
        return Padding(
          padding: EdgeInsets.only(bottom: index == labels.length - 1 ? 0 : 16),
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
                      labels[index],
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

class _RiderInfoCard extends StatelessWidget {
  const _RiderInfoCard({required this.title, required this.icon, required this.child});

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
              Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _PickupStatusPill extends StatelessWidget {
  const _PickupStatusPill({required this.pickupStatus});

  final int pickupStatus;

  @override
  Widget build(BuildContext context) {
    final palette = switch (pickupStatus) {
      1 => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
      2 => (const Color(0xFF0F766E), const Color(0xFFCCFBF1)),
      3 => (const Color(0xFFB45309), const Color(0xFFFEF3C7)),
      4 => (const Color(0xFF166534), const Color(0xFFDCFCE7)),
      _ => (const Color(0xFF475569), const Color(0xFFE2E8F0)),
    };
    final label = switch (pickupStatus) {
      1 => 'Available',
      2 => 'Claimed',
      3 => 'Out for Delivery',
      4 => 'Delivered',
      _ => 'Pending',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: palette.$2, borderRadius: BorderRadius.circular(999)),
      child: Text(label, style: TextStyle(color: palette.$1, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

class _HeroPill extends StatelessWidget {
  const _HeroPill({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: foregroundColor,
              fontWeight: FontWeight.w800,
            ),
      ),
    );
  }
}

class _RiderDashboardSegmentButton extends StatelessWidget {
  const _RiderDashboardSegmentButton({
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

class _InlineInfo extends StatelessWidget {
  const _InlineInfo({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.45),
        children: [
          TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF475569))),
          TextSpan(text: value.isEmpty ? '—' : value),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF475569), fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF0F172A)),
          ),
        ),
      ],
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

int? _nullableInt(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value.toString());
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

String _extensionFromFileName(String fileName, {String? fallback}) {
  final normalizedFallback = (fallback ?? '').trim().toLowerCase();
  final dotIndex = fileName.lastIndexOf('.');
  if (dotIndex >= 0 && dotIndex < fileName.length - 1) {
    final extension = fileName.substring(dotIndex + 1).trim().toLowerCase();
    if (extension.isNotEmpty) {
      return extension;
    }
  }
  return normalizedFallback.isEmpty ? 'jpg' : normalizedFallback;
}

String _sanitizeStorageFileName(String fileName, {required String fallbackExtension}) {
  final extension = fallbackExtension.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
  final baseName = fileName.replaceFirst(RegExp(r'\.[^.]+$'), '');
  final sanitizedBase = baseName
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^[_\.]+|[_\.]+$'), '');
  final safeBase = sanitizedBase.isEmpty ? 'proof' : sanitizedBase;
  return '$safeBase.$extension';
}

String _mimeTypeForExtension(String extension) {
  switch (extension.toLowerCase()) {
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    case 'jpg':
    case 'jpeg':
    default:
      return 'image/jpeg';
  }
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
