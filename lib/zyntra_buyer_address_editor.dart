import 'package:flutter/material.dart';
import 'package:zyntra/ph_address_service.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraBuyerAddressDraft {
  const ZyntraBuyerAddressDraft({
    required this.floorUnitNumber,
    required this.region,
    required this.province,
    required this.cityMunicipality,
    required this.barangay,
    required this.street,
    required this.otherNotes,
  });

  final String floorUnitNumber;
  final String region;
  final String province;
  final String cityMunicipality;
  final String barangay;
  final String street;
  final String otherNotes;

  factory ZyntraBuyerAddressDraft.fromProfile(ZyntraAddressProfile? profile) {
    return ZyntraBuyerAddressDraft(
      floorUnitNumber: profile?.floorUnitNumber?.trim() ?? '',
      region: profile?.region?.trim() ?? '',
      province: profile?.province?.trim() ?? '',
      cityMunicipality: profile?.cityMunicipality?.trim() ?? '',
      barangay: profile?.barangay?.trim() ?? '',
      street: profile?.street?.trim() ?? '',
      otherNotes: profile?.otherNotes?.trim() ?? '',
    );
  }

  Map<String, dynamic> toRpcParams() {
    return <String, dynamic>{
      'p_floor_unit_number': floorUnitNumber.trim().isEmpty ? null : floorUnitNumber.trim(),
      'p_region': region.trim(),
      'p_province': province.trim(),
      'p_city_municipality': cityMunicipality.trim(),
      'p_barangay': barangay.trim(),
      'p_street': street.trim(),
      'p_other_notes': otherNotes.trim().isEmpty ? null : otherNotes.trim(),
    };
  }
}

Future<ZyntraBuyerAddressDraft?> showZyntraBuyerAddressEditor(
  BuildContext context, {
  ZyntraAddressProfile? initialAddress,
  String title = 'Shipping Address',
  String subtitle = 'Add or update the delivery address used for your buyer orders.',
  String submitLabel = 'Save Address',
}) {
  return showModalBottomSheet<ZyntraBuyerAddressDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) => _BuyerAddressEditorSheet(
      initialAddress: initialAddress,
      title: title,
      subtitle: subtitle,
      submitLabel: submitLabel,
    ),
  );
}

class _BuyerAddressEditorSheet extends StatefulWidget {
  const _BuyerAddressEditorSheet({
    required this.initialAddress,
    required this.title,
    required this.subtitle,
    required this.submitLabel,
  });

  final ZyntraAddressProfile? initialAddress;
  final String title;
  final String subtitle;
  final String submitLabel;

  @override
  State<_BuyerAddressEditorSheet> createState() => _BuyerAddressEditorSheetState();
}

class _BuyerAddressEditorSheetState extends State<_BuyerAddressEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  final _floorUnitController = TextEditingController();
  final _streetController = TextEditingController();
  final _otherNotesController = TextEditingController();

  PhAddressData? _addressData;
  Object? _addressLoadError;
  bool _loadingAddressData = true;
  PhRegion? _selectedRegion;
  PhProvince? _selectedProvince;
  PhCity? _selectedCity;
  PhBarangay? _selectedBarangay;

  List<PhProvince> get _availableProvinces =>
      _selectedRegion == null ? const <PhProvince>[] : _addressData?.provincesForRegion(_selectedRegion!.code) ?? const <PhProvince>[];

  List<PhCity> get _availableCities =>
      _selectedProvince == null ? const <PhCity>[] : _addressData?.citiesForProvince(_selectedProvince!.code) ?? const <PhCity>[];

  List<PhBarangay> get _availableBarangays =>
      _selectedCity == null ? const <PhBarangay>[] : _addressData?.barangaysForCity(_selectedCity!.code) ?? const <PhBarangay>[];

  @override
  void initState() {
    super.initState();
    final initial = ZyntraBuyerAddressDraft.fromProfile(widget.initialAddress);
    _floorUnitController.text = initial.floorUnitNumber;
    _streetController.text = initial.street;
    _otherNotesController.text = initial.otherNotes;
    _loadAddressData();
  }

  @override
  void dispose() {
    _floorUnitController.dispose();
    _streetController.dispose();
    _otherNotesController.dispose();
    super.dispose();
  }

  Future<void> _loadAddressData() async {
    setState(() {
      _loadingAddressData = true;
      _addressLoadError = null;
    });

    try {
      final addressData = await PhAddressService.load();
      if (!mounted) {
        return;
      }
      final initial = ZyntraBuyerAddressDraft.fromProfile(widget.initialAddress);
      final region = _findRegion(addressData.regions, initial.region);
      final provinces = region == null ? const <PhProvince>[] : addressData.provincesForRegion(region.code);
      final province = _findProvince(provinces, initial.province);
      final cities = province == null ? const <PhCity>[] : addressData.citiesForProvince(province.code);
      final city = _findCity(cities, initial.cityMunicipality);
      final barangays = city == null ? const <PhBarangay>[] : addressData.barangaysForCity(city.code);
      final barangay = _findBarangay(barangays, initial.barangay);
      setState(() {
        _addressData = addressData;
        _selectedRegion = region;
        _selectedProvince = province;
        _selectedCity = city;
        _selectedBarangay = barangay;
        _loadingAddressData = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _addressLoadError = error;
        _loadingAddressData = false;
      });
    }
  }

  PhRegion? _findRegion(List<PhRegion> values, String raw) {
    for (final value in values) {
      if (_matchesAddressValue(raw, value.name, value.code)) {
        return value;
      }
    }
    return null;
  }

  PhProvince? _findProvince(List<PhProvince> values, String raw) {
    for (final value in values) {
      if (_matchesAddressValue(raw, value.name, value.code)) {
        return value;
      }
    }
    return null;
  }

  PhCity? _findCity(List<PhCity> values, String raw) {
    for (final value in values) {
      if (_matchesAddressValue(raw, value.name, value.code)) {
        return value;
      }
    }
    return null;
  }

  PhBarangay? _findBarangay(List<PhBarangay> values, String raw) {
    for (final value in values) {
      if (_matchesAddressValue(raw, value.name, value.code)) {
        return value;
      }
    }
    return null;
  }

  bool _matchesAddressValue(String raw, String name, String code) {
    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    return normalized == name.trim().toLowerCase() || normalized == code.trim().toLowerCase();
  }

  InputDecoration _fieldDecoration({required String label, required IconData icon}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFFDC2626)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.4),
      ),
    );
  }

  void _submit() {
    final form = _formKey.currentState;
    if (form == null || !form.validate()) {
      return;
    }

    Navigator.of(context).pop(
      ZyntraBuyerAddressDraft(
        floorUnitNumber: _floorUnitController.text.trim(),
        region: _selectedRegion!.name,
        province: _selectedProvince!.name,
        cityMunicipality: _selectedCity!.name,
        barangay: _selectedBarangay!.name,
        street: _streetController.text.trim(),
        otherNotes: _otherNotesController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
                widget.title,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                widget.subtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
              ),
              const SizedBox(height: 18),
              if (_loadingAddressData)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_addressLoadError != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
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
                        'Please reload the Philippine address data and try again.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _loadAddressData,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Reload Address Data'),
                      ),
                    ],
                  ),
                )
              else ...[
                TextFormField(
                  controller: _floorUnitController,
                  decoration: _fieldDecoration(label: 'House / Unit / Floor', icon: Icons.apartment_rounded),
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<PhRegion>(
                  initialValue: _selectedRegion,
                  isExpanded: true,
                  items: (_addressData?.regions ?? const <PhRegion>[])
                      .map((region) => DropdownMenuItem<PhRegion>(value: region, child: Text(region.name, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (value) {
                    setState(() {
                      _selectedRegion = value;
                      _selectedProvince = null;
                      _selectedCity = null;
                      _selectedBarangay = null;
                    });
                  },
                  validator: (value) => value == null ? 'Select a region.' : null,
                  decoration: _fieldDecoration(label: 'Region', icon: Icons.map_outlined),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<PhProvince>(
                  initialValue: _selectedProvince,
                  isExpanded: true,
                  items: _availableProvinces
                      .map((province) => DropdownMenuItem<PhProvince>(value: province, child: Text(province.name, overflow: TextOverflow.ellipsis)))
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
                  validator: (value) => value == null ? 'Select a province.' : null,
                  decoration: _fieldDecoration(label: 'Province', icon: Icons.place_outlined),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<PhCity>(
                  initialValue: _selectedCity,
                  isExpanded: true,
                  items: _availableCities
                      .map((city) => DropdownMenuItem<PhCity>(value: city, child: Text(city.name, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: _selectedProvince == null
                      ? null
                      : (value) {
                          setState(() {
                            _selectedCity = value;
                            _selectedBarangay = null;
                          });
                        },
                  validator: (value) => value == null ? 'Select a city or municipality.' : null,
                  decoration: _fieldDecoration(label: 'City / Municipality', icon: Icons.location_city_outlined),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<PhBarangay>(
                  initialValue: _selectedBarangay,
                  isExpanded: true,
                  items: _availableBarangays
                      .map((barangay) => DropdownMenuItem<PhBarangay>(value: barangay, child: Text(barangay.name, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: _selectedCity == null ? null : (value) => setState(() => _selectedBarangay = value),
                  validator: (value) => value == null ? 'Select a barangay.' : null,
                  decoration: _fieldDecoration(label: 'Barangay', icon: Icons.location_on_outlined),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _streetController,
                  decoration: _fieldDecoration(label: 'Street Address', icon: Icons.home_work_outlined),
                  textInputAction: TextInputAction.next,
                  validator: (value) => (value == null || value.trim().isEmpty) ? 'Enter a street address.' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _otherNotesController,
                  decoration: _fieldDecoration(label: 'Delivery Notes', icon: Icons.sticky_note_2_outlined),
                  maxLines: 3,
                  textInputAction: TextInputAction.done,
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _loadingAddressData || _addressLoadError != null ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: Text(widget.submitLabel),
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
