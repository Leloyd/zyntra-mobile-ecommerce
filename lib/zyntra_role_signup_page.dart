import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/ph_address_service.dart';
import 'package:zyntra/supabase_config.dart';
import 'package:zyntra/widgets/zyntra_bottom_nav.dart';
import 'package:zyntra/zyntra_app_shell.dart';
import 'package:zyntra/zyntra_password_policy.dart';
import 'package:zyntra/zyntra_role_signup_service.dart';

enum ZyntraRoleSignupType { seller, delivery }

class ZyntraRoleSignupPage extends StatefulWidget {
  const ZyntraRoleSignupPage.seller({super.key}) : type = ZyntraRoleSignupType.seller;

  const ZyntraRoleSignupPage.delivery({super.key}) : type = ZyntraRoleSignupType.delivery;

  final ZyntraRoleSignupType type;

  @override
  State<ZyntraRoleSignupPage> createState() => _ZyntraRoleSignupPageState();
}

class _ZyntraRoleSignupPageState extends State<ZyntraRoleSignupPage> {
  final _fullNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _storeNameController = TextEditingController();
  final _storeDescriptionController = TextEditingController();
  final _plateNumberController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _streetController = TextEditingController();

  PhAddressData? _addressData;
  Object? _addressLoadError;
  int _currentStep = 0;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _agreeToTerms = true;
  bool _isSubmitting = false;
  bool _isLoadingAddressData = true;
  String? _vehicleType;
  PhRegion? _selectedRegion;
  PhProvince? _selectedProvince;
  PhCity? _selectedCity;
  PhBarangay? _selectedBarangay;
  ZyntraPickedDocument? _primaryDocument;
  ZyntraPickedDocument? _secondaryDocument;

  bool get _isSeller => widget.type == ZyntraRoleSignupType.seller;

  List<String> get _stepLabels => _isSeller
      ? const ['Personal', 'Business', 'Password', 'Address', 'Documents']
      : const ['Personal', 'Vehicle', 'Password', 'Address', 'Documents'];

  String get _title => _isSeller ? 'Start Your Electronics Store' : 'Join Our Driver Network';
  String get _subtitle => _isSeller
      ? 'Join thousands of successful tech sellers.'
      : 'Start earning with flexible delivery opportunities.';
  IconData get _heroIcon => _isSeller ? Icons.storefront_rounded : Icons.local_shipping_rounded;
  String get _submitLabel => _isSeller ? 'Launch My Store' : 'Submit Application';
  String get _termsLabel => _isSeller ? 'Seller Terms & Conditions' : 'Driver Terms & Conditions';
  String get _primaryDocumentLabel => _isSeller ? 'Government ID' : 'Driver\'s License';
  String get _secondaryDocumentLabel => _isSeller ? 'Business Permit' : 'Government ID';
  bool get _secondaryDocumentRequired => true;

  List<PhProvince> get _availableProvinces =>
      _selectedRegion == null ? const [] : _addressData?.provincesForRegion(_selectedRegion!.code) ?? const [];

  List<PhCity> get _availableCities =>
      _selectedProvince == null ? const [] : _addressData?.citiesForProvince(_selectedProvince!.code) ?? const [];

  List<PhBarangay> get _availableBarangays =>
      _selectedCity == null ? const [] : _addressData?.barangaysForCity(_selectedCity!.code) ?? const [];

  @override
  void initState() {
    super.initState();
    _loadAddressData();
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _storeNameController.dispose();
    _storeDescriptionController.dispose();
    _plateNumberController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _streetController.dispose();
    super.dispose();
  }

  Future<void> _loadAddressData() async {
    setState(() {
      _isLoadingAddressData = true;
      _addressLoadError = null;
    });

    try {
      final addressData = await PhAddressService.load();
      if (!mounted) {
        return;
      }
      setState(() {
        _addressData = addressData;
        _isLoadingAddressData = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _addressLoadError = error;
        _isLoadingAddressData = false;
      });
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _handleDestinationTap(int index) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => ZyntraAppShell(initialIndex: index)),
      (route) => false,
    );
  }

  (String, String) _splitName(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) {
      return ('', '');
    }
    if (parts.length == 1) {
      return (parts.first, '');
    }
    return (parts.first, parts.sublist(1).join(' '));
  }

  bool _validateStep() {
    if (_currentStep == 0) {
      if (_fullNameController.text.trim().isEmpty ||
          _emailController.text.trim().isEmpty ||
          _phoneController.text.trim().isEmpty) {
        _showMessage('Complete your personal information to continue.');
        return false;
      }
      return true;
    }

    if (_currentStep == 1) {
      if (_isSeller) {
        if (_storeNameController.text.trim().isEmpty || _storeDescriptionController.text.trim().isEmpty) {
          _showMessage('Complete your business information to continue.');
          return false;
        }
      } else if ((_vehicleType ?? '').isEmpty || _plateNumberController.text.trim().isEmpty) {
        _showMessage('Complete your vehicle information to continue.');
        return false;
      }
      return true;
    }

    if (_currentStep == 2) {
      if (_passwordController.text.isEmpty || _confirmPasswordController.text.isEmpty) {
        _showMessage('Enter and confirm your password to continue.');
        return false;
      }
      if (_passwordController.text != _confirmPasswordController.text) {
        _showMessage('Passwords do not match.');
        return false;
      }
      if (!zyntraIsStrongPassword(_passwordController.text)) {
        _showMessage(zyntraPasswordPolicyMessage);
        return false;
      }
      return true;
    }

    if (_currentStep == 3) {
      if (_selectedRegion == null ||
          _selectedProvince == null ||
          _selectedCity == null ||
          _selectedBarangay == null ||
          _streetController.text.trim().isEmpty) {
        _showMessage('Complete your address details to continue.');
        return false;
      }
      return true;
    }

    if (_primaryDocument == null) {
      _showMessage('Upload the required primary document before submitting.');
      return false;
    }
    if (_secondaryDocumentRequired && _secondaryDocument == null) {
      _showMessage('Upload the required supporting document before submitting.');
      return false;
    }
    if (!_agreeToTerms) {
      _showMessage('Agree to the terms to continue.');
      return false;
    }
    return true;
  }

  Future<void> _pickPrimaryDocument() async {
    try {
      final picked = await ZyntraRoleSignupService.pickDocument();
      if (picked == null || !mounted) {
        return;
      }
      setState(() {
        _primaryDocument = picked;
      });
    } on ZyntraRoleSignupException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _pickSecondaryDocument() async {
    try {
      final picked = await ZyntraRoleSignupService.pickDocument();
      if (picked == null || !mounted) {
        return;
      }
      setState(() {
        _secondaryDocument = picked;
      });
    } on ZyntraRoleSignupException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _submit() async {
    if (!_validateStep()) {
      return;
    }
    if (!ZyntraSupabaseConfig.isConfigured) {
      _showMessage(ZyntraSupabaseConfig.missingConfigurationMessage);
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    final (firstName, lastName) = _splitName(_fullNameController.text);

    try {
      final result = await ZyntraRoleSignupService.submit(
        ZyntraRoleSignupPayload(
          email: _emailController.text.trim(),
          password: _passwordController.text,
          firstName: firstName,
          lastName: lastName,
          fullName: _fullNameController.text.trim(),
          phone: _phoneController.text.trim(),
          signupType: _isSeller ? 'seller' : 'delivery',
          region: _selectedRegion!.name,
          province: _selectedProvince!.name,
          city: _selectedCity!.name,
          barangay: _selectedBarangay!.name,
          street: _streetController.text.trim(),
          primaryDocument: _primaryDocument!,
          secondaryDocument: _secondaryDocument,
          storeName: _isSeller ? _storeNameController.text.trim() : null,
          storeDescription: _isSeller ? _storeDescriptionController.text.trim() : null,
          vehicleType: _isSeller ? null : _vehicleType,
          plateNumber: _isSeller ? null : _plateNumberController.text.trim(),
        ),
      );

      if (!mounted) {
        return;
      }

      _showMessage(result.message);
      await Future<void>.delayed(const Duration(milliseconds: 250));

      if (!mounted) {
        return;
      }

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const ZyntraAppShell(initialIndex: 3)),
        (route) => false,
      );
    } on AuthException catch (error) {
      if (!mounted) {
        return;
      }
      _showMessage(error.message);
    } on ZyntraRoleSignupException catch (error) {
      if (!mounted) {
        return;
      }
      _showMessage(error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showMessage('Unable to create your account right now. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 420;
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(isCompact ? 16 : 20, 20, isCompact ? 16 : 20, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Container(
                      padding: EdgeInsets.all(isCompact ? 20 : 24),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.96),
                        borderRadius: BorderRadius.circular(28),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 24,
                            offset: Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2563EB),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(_heroIcon, color: Colors.white, size: 30),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Center(
                            child: Text(
                              _title,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: Text(
                              _subtitle,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: const Color(0xFF6B7280),
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          _StepStrip(labels: _stepLabels, currentStep: _currentStep),
                          const SizedBox(height: 24),
                          ..._buildStepFields(isCompact),
                          const SizedBox(height: 18),
                          if (_currentStep == 4)
                            CheckboxListTile(
                              value: _agreeToTerms,
                              onChanged: (value) => setState(() => _agreeToTerms = value ?? false),
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(
                                'I agree to the $_termsLabel',
                                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF6B7280)),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (_currentStep > 0)
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => setState(() => _currentStep -= 1),
                                    child: const Text('Previous'),
                                  ),
                                ),
                              if (_currentStep > 0) const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _isSubmitting
                                      ? null
                                      : _currentStep == 4
                                          ? _submit
                                          : () {
                                              if (_validateStep()) {
                                                setState(() => _currentStep += 1);
                                              }
                                            },
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF2563EB),
                                    padding: const EdgeInsets.symmetric(vertical: 18),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                  ),
                                  icon: _isSubmitting
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : Icon(
                                          _currentStep == 4
                                              ? Icons.check_circle_rounded
                                              : Icons.arrow_forward_rounded,
                                        ),
                                  label: Text(
                                    _currentStep == 4 ? (_isSubmitting ? 'Submitting...' : _submitLabel) : 'Next',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
      bottomNavigationBar: ZyntraBottomNav(
        selectedIndex: 3,
        onDestinationSelected: _handleDestinationTap,
      ),
    );
  }

  List<Widget> _buildStepFields(bool isCompact) {
    switch (_currentStep) {
      case 0:
        return [
          _RoleInputField(
            label: 'Full Name',
            hintText: _isSeller ? 'Juan Dela Cruz' : 'Juan Santos',
            controller: _fullNameController,
            prefixIcon: Icons.person_outline_rounded,
          ),
          const SizedBox(height: 18),
          _RoleInputField(
            label: 'Email',
            hintText: _isSeller ? 'seller@zyntra.com' : 'driver@zyntra.com',
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            prefixIcon: Icons.email_outlined,
          ),
          const SizedBox(height: 18),
          _RoleInputField(
            label: 'Phone',
            hintText: '+63 917 123 4567',
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            prefixIcon: Icons.phone_outlined,
          ),
        ];
      case 1:
        return _isSeller
            ? [
                _RoleInputField(
                  label: 'Store Name',
                  hintText: 'TechHub Philippines',
                  controller: _storeNameController,
                  prefixIcon: Icons.store_mall_directory_outlined,
                ),
                const SizedBox(height: 18),
                _RoleInputField(
                  label: 'Store Description',
                  hintText: 'Tell buyers about your product focus and service promise.',
                  controller: _storeDescriptionController,
                  prefixIcon: Icons.description_outlined,
                  maxLines: 4,
                ),
              ]
            : [
                DropdownButtonFormField<String>(
                  initialValue: _vehicleType,
                  items: const [
                    DropdownMenuItem(value: 'motorcycle', child: Text('Motorcycle')),
                    DropdownMenuItem(value: 'car', child: Text('Car')),
                  ],
                  onChanged: (value) => setState(() => _vehicleType = value),
                  decoration: _fieldDecoration(
                    label: 'Vehicle Type',
                    prefixIcon: Icons.two_wheeler_outlined,
                  ),
                ),
                const SizedBox(height: 18),
                _RoleInputField(
                  label: 'Plate Number',
                  hintText: 'ABC 1234',
                  controller: _plateNumberController,
                  prefixIcon: Icons.pin_outlined,
                ),
              ];
      case 2:
        return [
          _RoleInputField(
            label: 'Password',
            hintText: 'Min. 8 characters',
            controller: _passwordController,
            prefixIcon: Icons.key_outlined,
            obscureText: _obscurePassword,
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(_obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            ),
          ),
          const SizedBox(height: 18),
          _RoleInputField(
            label: 'Confirm Password',
            hintText: 'Confirm your password',
            controller: _confirmPasswordController,
            prefixIcon: Icons.shield_outlined,
            obscureText: _obscureConfirmPassword,
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
              icon: Icon(
                _obscureConfirmPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              ),
            ),
          ),
        ];
      case 3:
        if (_isLoadingAddressData) {
          return const [
            SizedBox(height: 24),
            Center(child: CircularProgressIndicator()),
            SizedBox(height: 8),
            Center(child: Text('Loading Philippine address data...')),
          ];
        }

        if (_addressLoadError != null) {
          return [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Unable to load address choices.',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Try reloading the address data and then continue your application.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFF6B7280),
                          height: 1.45,
                        ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _loadAddressData,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Reload Address Data'),
                  ),
                ],
              ),
            ),
          ];
        }

        return [
          _responsivePair(
            isCompact: isCompact,
            first: DropdownButtonFormField<PhRegion>(
              initialValue: _selectedRegion,
              isExpanded: true,
              items: (_addressData?.regions ?? const [])
                  .map(
                    (region) => DropdownMenuItem(
                      value: region,
                      child: Text(
                        region.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              selectedItemBuilder: (context) => (_addressData?.regions ?? const [])
                  .map(
                    (region) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        region.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                setState(() {
                  _selectedRegion = value;
                  _selectedProvince = null;
                  _selectedCity = null;
                  _selectedBarangay = null;
                });
              },
              decoration: _fieldDecoration(label: 'Region', prefixIcon: Icons.map_outlined),
            ),
            second: DropdownButtonFormField<PhProvince>(
              initialValue: _selectedProvince,
              isExpanded: true,
              items: _availableProvinces
                  .map(
                    (province) => DropdownMenuItem(
                      value: province,
                      child: Text(
                        province.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              selectedItemBuilder: (context) => _availableProvinces
                  .map(
                    (province) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        province.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: _selectedRegion == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedProvince = value;
                        _selectedCity = null;
                        _selectedBarangay = null;
                      });
                    },
              decoration: _fieldDecoration(label: 'Province', prefixIcon: Icons.place_outlined),
            ),
          ),
          const SizedBox(height: 18),
          _responsivePair(
            isCompact: isCompact,
            first: DropdownButtonFormField<PhCity>(
              initialValue: _selectedCity,
              isExpanded: true,
              items: _availableCities
                  .map(
                    (city) => DropdownMenuItem(
                      value: city,
                      child: Text(
                        city.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              selectedItemBuilder: (context) => _availableCities
                  .map(
                    (city) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        city.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: _selectedProvince == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedCity = value;
                        _selectedBarangay = null;
                      });
                    },
              decoration: _fieldDecoration(
                label: 'City / Municipality',
                prefixIcon: Icons.location_city_outlined,
              ),
            ),
            second: DropdownButtonFormField<PhBarangay>(
              initialValue: _selectedBarangay,
              isExpanded: true,
              items: _availableBarangays
                  .map(
                    (barangay) => DropdownMenuItem(
                      value: barangay,
                      child: Text(
                        barangay.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              selectedItemBuilder: (context) => _availableBarangays
                  .map(
                    (barangay) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        barangay.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: _selectedCity == null ? null : (value) => setState(() => _selectedBarangay = value),
              decoration: _fieldDecoration(label: 'Barangay', prefixIcon: Icons.location_on_outlined),
            ),
          ),
          const SizedBox(height: 18),
          _RoleInputField(
            label: 'Street Address',
            hintText: _isSeller ? 'Bldg/Unit No., Street' : 'House/Unit No., Street',
            controller: _streetController,
            prefixIcon: Icons.home_work_outlined,
          ),
        ];
      default:
        return [
          _RoleDocumentPickerTile(
            title: _primaryDocumentLabel,
            subtitle: _isSeller
                ? 'Upload a government ID image or PDF for seller verification.'
                : 'Upload your driver\'s license image or PDF for rider verification.',
            document: _primaryDocument,
            onPick: _pickPrimaryDocument,
            onClear: _primaryDocument == null ? null : () => setState(() => _primaryDocument = null),
          ),
          const SizedBox(height: 14),
          _RoleDocumentPickerTile(
            title: _secondaryDocumentLabel,
            subtitle: _isSeller
                ? 'Upload your business permit image or PDF for seller verification.'
                : 'Upload a government ID image or PDF for the delivery partner record.',
            document: _secondaryDocument,
            onPick: _pickSecondaryDocument,
            onClear: _secondaryDocument == null ? null : () => setState(() => _secondaryDocument = null),
            required: _secondaryDocumentRequired,
          ),
        ];
    }
  }

  Widget _responsivePair({
    required bool isCompact,
    required Widget first,
    required Widget second,
  }) {
    if (isCompact) {
      return Column(
        children: [
          first,
          const SizedBox(height: 18),
          second,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const SizedBox(width: 12),
        Expanded(child: second),
      ],
    );
  }
}

InputDecoration _fieldDecoration({required String label, required IconData prefixIcon}) {
  return InputDecoration(
    labelText: label,
    prefixIcon: Icon(prefixIcon),
    filled: true,
    fillColor: const Color(0xFFF8FAFC),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide.none,
    ),
  );
}

class _StepStrip extends StatelessWidget {
  const _StepStrip({required this.labels, required this.currentStep});

  final List<String> labels;
  final int currentStep;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: List.generate(labels.length, (index) {
            final isActive = index == currentStep;
            final isComplete = index < currentStep;
            return Expanded(
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: isActive || isComplete ? const Color(0xFF2563EB) : const Color(0xFFE5E7EB),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          color: isActive || isComplete ? Colors.white : const Color(0xFF6B7280),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (index != labels.length - 1)
                    Expanded(
                      child: Container(
                        height: 2,
                        color: isComplete ? const Color(0xFF2563EB) : const Color(0xFFE5E7EB),
                      ),
                    ),
                ],
              ),
            );
          }),
        ),
        const SizedBox(height: 10),
        Text(
          labels[currentStep],
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: const Color(0xFF2563EB),
          ),
        ),
      ],
    );
  }
}

class _RoleInputField extends StatelessWidget {
  const _RoleInputField({
    required this.label,
    required this.hintText,
    required this.controller,
    this.keyboardType,
    this.prefixIcon,
    this.suffixIcon,
    this.obscureText = false,
    this.maxLines = 1,
  });

  final String label;
  final String hintText;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final bool obscureText;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscureText,
      maxLines: maxLines,
      minLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _RoleDocumentPickerTile extends StatelessWidget {
  const _RoleDocumentPickerTile({
    required this.title,
    required this.subtitle,
    required this.document,
    required this.onPick,
    this.onClear,
    this.required = true,
  });

  final String title;
  final String subtitle;
  final ZyntraPickedDocument? document;
  final VoidCallback onPick;
  final VoidCallback? onClear;
  final bool required;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            required ? title : '$title (Optional)',
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
                  color: const Color(0xFF6B7280),
                  height: 1.45,
                ),
          ),
          const SizedBox(height: 14),
          if (document != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  const Icon(Icons.description_outlined, color: Color(0xFF2563EB)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      document!.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (onClear != null)
                    IconButton(
                      onPressed: onClear,
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
            ),
          if (document != null) const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: onPick,
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(document == null ? 'Choose File' : 'Replace File'),
              ),
              if (document != null && onClear != null)
                OutlinedButton.icon(
                  onPressed: onClear,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
