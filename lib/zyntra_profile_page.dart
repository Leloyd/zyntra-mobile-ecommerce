import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_buyer_address_editor.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraProfilePage extends StatefulWidget {
  const ZyntraProfilePage({super.key});

  @override
  State<ZyntraProfilePage> createState() => _ZyntraProfilePageState();
}

class _ZyntraProfilePageState extends State<ZyntraProfilePage> {
  bool _isSigningOut = false;
  bool _isSavingAddress = false;
  bool _isSavingPersonalInfo = false;

  Future<void> _signOut() async {
    setState(() {
      _isSigningOut = true;
    });

    try {
      final session = ZyntraSessionScope.read(context);
      await session.signOut();

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Signed out successfully.')),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to sign out right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSigningOut = false;
        });
      }
    }
  }

  Future<void> _editPersonalInfo(ZyntraSessionProfile profile) async {
    if (_isSavingPersonalInfo || profile.userId <= 0) {
      return;
    }

    final draft = await _showZyntraPersonalInfoEditor(
      context,
      initialFirstName: profile.firstName,
      initialLastName: profile.lastName,
      initialPhone: profile.phone,
      email: profile.email,
    );
    if (draft == null) {
      return;
    }

    if (!mounted) {
      return;
    }

    final session = ZyntraSessionScope.read(context);
    final messenger = ScaffoldMessenger.maybeOf(context);

    setState(() {
      _isSavingPersonalInfo = true;
    });

    try {
      await Supabase.instance.client.rpc(
        'update_personal_info',
        params: {
          'p_firstname': draft.firstName,
          'p_lastname': draft.lastName,
          'p_phone': draft.phone,
        },
      );
      await session.refresh();
      if (!mounted) {
        return;
      }
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Personal details updated.')),
        );
      }
    } on PostgrestException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to update your profile right now.' : error.message)),
        );
      }
    } catch (_) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to update your profile right now.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingPersonalInfo = false;
        });
      }
    }
  }

  Future<void> _editBuyerAddress(ZyntraSessionProfile profile) async {
    if (_isSavingAddress || profile.role != ZyntraUserRole.buyer || profile.userId <= 0) {
      return;
    }

    final draft = await showZyntraBuyerAddressEditor(
      context,
      initialAddress: profile.addressProfile,
      title: 'Shipping Address',
      subtitle: 'Set the delivery address used for your buyer orders and checkout.',
      submitLabel: profile.addressProfile?.formattedAddress == null ? 'Add Address' : 'Save Address',
    );
    if (draft == null) {
      return;
    }

    if (!mounted) {
      return;
    }

    final session = ZyntraSessionScope.read(context);
    final messenger = ScaffoldMessenger.maybeOf(context);

    setState(() {
      _isSavingAddress = true;
    });

    try {
      await Supabase.instance.client.rpc('buyer_save_address', params: draft.toRpcParams());
      await session.refresh();
      if (!mounted) {
        return;
      }
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Shipping address saved.')),
        );
      }
    } on PostgrestException catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error.message.isEmpty ? 'Unable to save your address right now.' : error.message)),
        );
      }
    } catch (_) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Unable to save your address right now.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSavingAddress = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;

    if (profile == null) {
      return const ColoredBox(
        color: Color(0xFFF6F8FC),
        child: SafeArea(
          bottom: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ProfileHeroCard(profile: profile),
                  const SizedBox(height: 18),
                  _buildPrimaryCard(profile),
                  const SizedBox(height: 18),
                  _buildSecondaryCard(profile),
                  if (_buildRoleSpecificCard(profile) case final roleCard?) ...[
                    const SizedBox(height: 18),
                    roleCard,
                  ],
                  const SizedBox(height: 18),
                  _buildSecurityCard(theme),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryCard(ZyntraSessionProfile profile) {
    return _InfoCard(
      icon: Icons.person_outline_rounded,
      title: profile.role == ZyntraUserRole.buyer ? 'Personal Details' : 'Account Owner',
      subtitle: profile.role == ZyntraUserRole.buyer
          ? 'Your account information across the app.'
          : 'Identity and contact details linked to this ${profile.roleLabel.toLowerCase()} account.',
      action: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _isSavingPersonalInfo ? null : () => _editPersonalInfo(profile),
          icon: _isSavingPersonalInfo
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.edit_outlined),
          label: Text(_isSavingPersonalInfo ? 'Saving Details...' : 'Edit Personal Details'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          ),
        ),
      ),
      child: _DetailsGrid(
        items: [
          _DetailItem(icon: Icons.person_outline_rounded, label: 'First name', value: (profile.firstName ?? '').trim().isEmpty ? 'Add your first name' : profile.firstName!),
          _DetailItem(icon: Icons.badge_outlined, label: 'Last name', value: (profile.lastName ?? '').trim().isEmpty ? 'Add your last name' : profile.lastName!),
          _DetailItem(icon: Icons.mail_outline_rounded, label: 'Email', value: profile.email),
          _DetailItem(icon: Icons.phone_rounded, label: 'Phone', value: profile.phone ?? 'Add a phone number'),
          _DetailItem(icon: Icons.badge_rounded, label: 'Role', value: profile.roleLabel),
        ],
      ),
    );
  }

  Widget? _buildRoleSpecificCard(ZyntraSessionProfile profile) {
    if (profile.role == ZyntraUserRole.seller && profile.sellerProfile != null) {
      return _InfoCard(
        icon: Icons.storefront_rounded,
        badge: _sellerStatusLabel(profile.sellerProfile!.status),
        title: 'Store Profile',
        subtitle: 'Business identity, marketplace status, and submitted documents.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SellerSpotlight(profile: profile.sellerProfile!),
            const SizedBox(height: 18),
            _DetailsGrid(
              items: [
                _DetailItem(icon: Icons.storefront_rounded, label: 'Store name', value: profile.sellerProfile!.storeName ?? '—'),
                _DetailItem(icon: Icons.verified_rounded, label: 'Status', value: _sellerStatusLabel(profile.sellerProfile!.status)),
                _DetailItem(icon: Icons.location_city_rounded, label: 'Store city', value: profile.sellerProfile!.city ?? '—'),
                _DetailItem(icon: Icons.map_rounded, label: 'Store region', value: profile.sellerProfile!.region ?? '—'),
                _DetailItem(icon: Icons.description_outlined, label: 'Documents', value: _sellerDocumentsLabel(profile.sellerProfile!)),
                _DetailItem(icon: Icons.subject_rounded, label: 'Description', value: profile.sellerProfile!.description ?? '—'),
              ],
            ),
          ],
        ),
      );
    }

    if (profile.role == ZyntraUserRole.rider && profile.riderProfile != null) {
      return _InfoCard(
        icon: Icons.two_wheeler_rounded,
        badge: _riderStatusLabel(profile.riderProfile!.status),
        title: 'Rider Credentials',
        subtitle: 'Vehicle and compliance data on file.',
        child: _DetailsGrid(
          items: [
            _DetailItem(icon: Icons.two_wheeler_rounded, label: 'Vehicle type', value: profile.riderProfile!.vehicleType ?? '—'),
            _DetailItem(icon: Icons.pin_rounded, label: 'Plate number', value: profile.riderProfile!.plateNumber ?? '—'),
            _DetailItem(icon: Icons.verified_rounded, label: 'Status', value: _riderStatusLabel(profile.riderProfile!.status)),
            _DetailItem(icon: Icons.location_city_rounded, label: 'Service city', value: profile.riderProfile!.city ?? '—'),
            _DetailItem(icon: Icons.map_rounded, label: 'Service province', value: profile.riderProfile!.province ?? '—'),
            _DetailItem(icon: Icons.description_outlined, label: 'Documents', value: _riderDocumentsLabel(profile.riderProfile!)),
          ],
        ),
      );
    }

    return null;
  }

  Widget _buildSecurityCard(ThemeData theme) {
    return _InfoCard(
      icon: Icons.lock_outline_rounded,
      title: 'Security',
      subtitle: 'Your session stays active across the app until logout.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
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
                  child: const Icon(Icons.lock_rounded, color: Color(0xFF2563EB)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your account stays signed in across role-based screens until you log out.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF475569),
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isSigningOut ? null : _signOut,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              icon: _isSigningOut
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.logout_rounded),
              label: Text(_isSigningOut ? 'Signing Out...' : 'Logout'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecondaryCard(ZyntraSessionProfile profile) {
    if (profile.role == ZyntraUserRole.buyer) {
      return _InfoCard(
        icon: Icons.home_work_outlined,
        title: 'Shipping Details',
        subtitle: 'Default address used for buyer deliveries.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DetailsGrid(
              items: [
                _DetailItem(icon: Icons.home_work_outlined, label: 'Address', value: profile.addressProfile?.formattedAddress ?? 'No address on file'),
                _DetailItem(icon: Icons.sticky_note_2_outlined, label: 'Notes', value: profile.addressProfile?.otherNotes ?? 'No delivery instructions yet.'),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isSavingAddress ? null : () => _editBuyerAddress(profile),
                icon: _isSavingAddress
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(profile.addressProfile?.formattedAddress == null ? Icons.add_location_alt_outlined : Icons.edit_location_alt_outlined),
                label: Text(_isSavingAddress ? 'Saving Address...' : profile.addressProfile?.formattedAddress == null ? 'Add Address' : 'Edit Address'),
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

    if (profile.role == ZyntraUserRole.seller) {
      return _InfoCard(
        icon: Icons.account_balance_wallet_outlined,
        title: 'Seller Setup',
        subtitle: 'Verification and payout guidance for your storefront.',
        child: _DetailsGrid(
          items: [
            const _DetailItem(icon: Icons.verified_user_outlined, label: 'Verification', value: 'Upload a valid government ID and business permit for store verification.'),
            const _DetailItem(icon: Icons.account_balance_wallet_outlined, label: 'Payout channel', value: 'Provide an active bank account or e-wallet under the store owner.'),
          ],
        ),
      );
    }

    return _InfoCard(
      icon: Icons.account_balance_wallet_outlined,
      title: 'Rider Setup',
      subtitle: 'Finance reminders for rider onboarding.',
      child: _DetailsGrid(
        items: [
          const _DetailItem(icon: Icons.verified_user_outlined, label: 'Verification', value: 'Bank details must match your government ID.'),
          const _DetailItem(icon: Icons.account_balance_wallet_outlined, label: 'Payout channel', value: 'Submit cash card or e-wallet updates through rider support.'),
        ],
      ),
    );
  }
}

class _ProfileHeroCard extends StatelessWidget {
  const _ProfileHeroCard({required this.profile});

  final ZyntraSessionProfile profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sellerProfile = profile.sellerProfile;
    final displayTitle = profile.role == ZyntraUserRole.seller
        ? (sellerProfile?.storeName ?? profile.fullName)
        : profile.fullName;
    final subtitle = profile.role == ZyntraUserRole.seller
        ? profile.fullName
        : 'Manage your ${profile.roleLabel.toLowerCase()} account details';
    final summary = profile.role == ZyntraUserRole.seller
        ? (sellerProfile?.description ?? 'Your seller account profile and store identity on Zyntra.')
        : 'Your profile, contact details, and account status in one place.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1D4ED8), Color(0xFF4338CA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(30),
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
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(24),
                ),
                alignment: Alignment.center,
                child: Text(
                  profile.initials,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.role == ZyntraUserRole.seller ? 'Seller profile' : profile.role == ZyntraUserRole.buyer ? 'Welcome back' : 'Account profile',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.74),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      displayTitle,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      summary,
                      maxLines: profile.role == ZyntraUserRole.seller ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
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
              _HeroMetaChip(icon: Icons.badge_rounded, label: profile.roleLabel),
              _HeroMetaChip(icon: Icons.verified_rounded, label: _profileStatusSummary(profile)),
              _HeroMetaChip(icon: Icons.email_rounded, label: profile.email),
              if ((profile.primaryLocation ?? '').isNotEmpty)
                _HeroMetaChip(icon: Icons.location_on_rounded, label: profile.primaryLocation!),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _HeroSummaryRow(label: 'Member since', value: profile.joinDateLabel),
                const SizedBox(height: 10),
                _HeroSummaryRow(label: 'Contact', value: profile.phone ?? profile.email),
                const SizedBox(height: 10),
                _HeroSummaryRow(label: 'Primary location', value: profile.primaryLocation ?? 'Not added yet'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMetaChip extends StatelessWidget {
  const _HeroMetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.subtitle, required this.child, this.icon, this.badge, this.action});

  final String title;
  final String subtitle;
  final Widget child;
  final IconData? icon;
  final String? badge;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE5E7EB)),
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null) ...[
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: const Color(0xFF2563EB), size: 20),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: const Color(0xFF6B7280),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              if ((badge ?? '').isNotEmpty) ...[
                const SizedBox(width: 12),
                _SectionBadge(label: badge!),
              ],
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            height: 1,
            color: const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 18),
          child,
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}

class _PersonalInfoDraft {
  const _PersonalInfoDraft({required this.firstName, required this.lastName, required this.phone});

  final String firstName;
  final String lastName;
  final String? phone;
}

Future<_PersonalInfoDraft?> _showZyntraPersonalInfoEditor(
  BuildContext context, {
  required String? initialFirstName,
  required String? initialLastName,
  required String? initialPhone,
  required String email,
}) {
  return showModalBottomSheet<_PersonalInfoDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (context) => _PersonalInfoEditorSheet(
      initialFirstName: initialFirstName,
      initialLastName: initialLastName,
      initialPhone: initialPhone,
      email: email,
    ),
  );
}

class _PersonalInfoEditorSheet extends StatefulWidget {
  const _PersonalInfoEditorSheet({
    required this.initialFirstName,
    required this.initialLastName,
    required this.initialPhone,
    required this.email,
  });

  final String? initialFirstName;
  final String? initialLastName;
  final String? initialPhone;
  final String email;

  @override
  State<_PersonalInfoEditorSheet> createState() => _PersonalInfoEditorSheetState();
}

class _PersonalInfoEditorSheetState extends State<_PersonalInfoEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _firstNameController;
  late final TextEditingController _lastNameController;
  late final TextEditingController _phoneController;

  @override
  void initState() {
    super.initState();
    _firstNameController = TextEditingController(text: widget.initialFirstName ?? '');
    _lastNameController = TextEditingController(text: widget.initialLastName ?? '');
    _phoneController = TextEditingController(text: widget.initialPhone ?? '');
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    Navigator.of(context).pop(
      _PersonalInfoDraft(
        firstName: _firstNameController.text.trim(),
        lastName: _lastNameController.text.trim(),
        phone: _phoneController.text.trim().isEmpty ? null : _phoneController.text.trim(),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Edit personal information',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                'Update your first name, last name, and phone number. Email stays read-only just like the website.',
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _firstNameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: _profileInputDecoration('First name'),
                      validator: (value) => (value ?? '').trim().isEmpty ? 'First name is required.' : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _lastNameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: _profileInputDecoration('Last name'),
                      validator: (value) => (value ?? '').trim().isEmpty ? 'Last name is required.' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: _profileInputDecoration('Phone number').copyWith(hintText: '+63 xxx xxx xxxx'),
              ),
              const SizedBox(height: 14),
              TextFormField(
                initialValue: widget.email,
                readOnly: true,
                decoration: _profileInputDecoration('Email').copyWith(
                  suffixIcon: const Icon(Icons.lock_outline_rounded),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Need to update your email? Please contact support for verification.',
                style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.45),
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
                      child: const Text('Save changes'),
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

InputDecoration _profileInputDecoration(String label) {
  return InputDecoration(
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
}

class _SellerSpotlight extends StatelessWidget {
  const _SellerSpotlight({required this.profile});

  final ZyntraSellerProfile profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFF8FAFF), Color(0xFFEEF4FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFDCE7FB)),
      ),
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
                      profile.storeName ?? 'Seller storefront',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [profile.city, profile.province, profile.region]
                          .whereType<String>()
                          .where((value) => value.isNotEmpty)
                          .join(', ')
                          .trim()
                          .isEmpty
                          ? 'Location details are still being completed.'
                          : [profile.city, profile.province, profile.region]
                                .whereType<String>()
                                .where((value) => value.isNotEmpty)
                                .join(', '),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: const Color(0xFF475569),
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _SectionBadge(label: _sellerStatusLabel(profile.status)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _SpotlightPill(
                  icon: Icons.description_outlined,
                  label: profile.govIdPath == null || profile.businessPermitPath == null ? 'Documents incomplete' : 'Documents on file',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SpotlightPill(
                  icon: Icons.verified_user_outlined,
                  label: profile.updatedAt == null ? 'Awaiting review' : 'Profile synced',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionBadge extends StatelessWidget {
  const _SectionBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFE0E7FF),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: const Color(0xFF4338CA),
              fontWeight: FontWeight.w800,
            ),
          ),
    );
  }
}

class _SpotlightPill extends StatelessWidget {
  const _SpotlightPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF2563EB)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF334155),
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsGrid extends StatelessWidget {
  const _DetailsGrid({required this.items});

  final List<_DetailItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < items.length; index += 1) ...[
          if (index > 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Divider(height: 1, color: Color(0xFFE5E7EB)),
            ),
          _ProfileDetailRow(item: items[index]),
        ],
      ],
    );
  }
}

class _DetailItem {
  const _DetailItem({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;
}

class _HeroSummaryRow extends StatelessWidget {
  const _HeroSummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: Colors.white.withValues(alpha: 0.68),
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _ProfileDetailRow extends StatelessWidget {
  const _ProfileDetailRow({required this.item});

  final _DetailItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(item.icon, color: const Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: const Color(0xFF6B7280),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.value,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.45,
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

String _profileStatusSummary(ZyntraSessionProfile profile) {
  if (profile.role == ZyntraUserRole.seller) {
    return _sellerStatusLabel(profile.sellerProfile?.status);
  }
  if (profile.role == ZyntraUserRole.rider) {
    return _riderStatusLabel(profile.riderProfile?.status);
  }
  return 'Active buyer';
}

String _sellerStatusLabel(int? status) {
  return switch (status) {
    1 => 'Approved',
    2 => 'Rejected',
    _ => 'Pending review',
  };
}

String _riderStatusLabel(int? status) {
  return switch (status) {
    1 => 'Approved',
    2 => 'Rejected',
    3 => 'Active',
    4 => 'Inactive',
    _ => 'Pending review',
  };
}

String _sellerDocumentsLabel(ZyntraSellerProfile profile) {
  final govId = profile.govIdPath == null ? 'Government ID missing' : 'Government ID on file';
  final permit = profile.businessPermitPath == null ? 'Business permit missing' : 'Business permit on file';
  return '$govId • $permit';
}

String _riderDocumentsLabel(ZyntraRiderProfile profile) {
  final license = profile.driversLicensePath == null ? 'Driver\'s license missing' : 'Driver\'s license on file';
  final govId = profile.govIdPath == null ? 'Government ID missing' : 'Government ID on file';
  return '$license • $govId';
}
