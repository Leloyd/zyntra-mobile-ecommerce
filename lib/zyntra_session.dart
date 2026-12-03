import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zyntra/ph_address_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/supabase_config.dart';

enum ZyntraSessionStatus { loading, unauthenticated, authenticated, restricted }

enum ZyntraUserRole {
  admin(1, 'Admin'),
  buyer(2, 'Buyer'),
  seller(3, 'Seller'),
  rider(4, 'Rider'),
  unknown(0, 'Guest');

  const ZyntraUserRole(this.id, this.label);

  final int id;
  final String label;

  static ZyntraUserRole fromId(int? id) {
    return ZyntraUserRole.values.firstWhere(
      (role) => role.id == id,
      orElse: () => ZyntraUserRole.unknown,
    );
  }
}

class ZyntraSessionException implements Exception {
  const ZyntraSessionException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ZyntraAddressProfile {
  const ZyntraAddressProfile({
    this.floorUnitNumber,
    this.region,
    this.province,
    this.cityMunicipality,
    this.barangay,
    this.street,
    this.otherNotes,
  });

  final String? floorUnitNumber;
  final String? region;
  final String? province;
  final String? cityMunicipality;
  final String? barangay;
  final String? street;
  final String? otherNotes;

  factory ZyntraAddressProfile.fromMap(Map<String, dynamic> map) {
    return ZyntraAddressProfile(
      floorUnitNumber: _asTrimmedString(map['floor_unit_number']),
      region: _asTrimmedString(map['region']),
      province: _asTrimmedString(map['province']),
      cityMunicipality: _asTrimmedString(map['city_municipality']),
      barangay: _asTrimmedString(map['barangay']),
      street: _asTrimmedString(map['street']),
      otherNotes: _asTrimmedString(map['other_notes']),
    );
  }

  String? get formattedAddress {
    final segments = [
      floorUnitNumber,
      street,
      barangay,
      cityMunicipality,
      province,
      region,
    ].whereType<String>().where((value) => value.isNotEmpty).toList();

    if (segments.isEmpty) {
      return null;
    }

    return segments.join(', ');
  }
}

class ZyntraSellerProfile {
  const ZyntraSellerProfile({
    this.storeName,
    this.description,
    this.region,
    this.province,
    this.city,
    this.barangay,
    this.street,
    this.govIdPath,
    this.businessPermitPath,
    this.status,
    this.updatedAt,
  });

  final String? storeName;
  final String? description;
  final String? region;
  final String? province;
  final String? city;
  final String? barangay;
  final String? street;
  final String? govIdPath;
  final String? businessPermitPath;
  final int? status;
  final DateTime? updatedAt;

  factory ZyntraSellerProfile.fromMap(Map<String, dynamic> map) {
    return ZyntraSellerProfile(
      storeName: _asTrimmedString(map['store_name']),
      description: _asTrimmedString(map['description']),
      region: _asTrimmedString(map['region']),
      province: _asTrimmedString(map['province']),
      city: _asTrimmedString(map['city']),
      barangay: _asTrimmedString(map['barangay']),
      street: _asTrimmedString(map['street']),
      govIdPath: _asTrimmedString(map['gov_id_path']),
      businessPermitPath: _asTrimmedString(map['business_permit_path']),
      status: _asInt(map['status']),
      updatedAt: _asDateTime(map['updated_at']),
    );
  }
}

class ZyntraRiderProfile {
  const ZyntraRiderProfile({
    this.fullName,
    this.email,
    this.phone,
    this.vehicleType,
    this.plateNumber,
    this.region,
    this.province,
    this.city,
    this.barangay,
    this.street,
    this.driversLicensePath,
    this.govIdPath,
    this.status,
    this.updatedAt,
  });

  final String? fullName;
  final String? email;
  final String? phone;
  final String? vehicleType;
  final String? plateNumber;
  final String? region;
  final String? province;
  final String? city;
  final String? barangay;
  final String? street;
  final String? driversLicensePath;
  final String? govIdPath;
  final int? status;
  final DateTime? updatedAt;

  factory ZyntraRiderProfile.fromMap(Map<String, dynamic> map) {
    return ZyntraRiderProfile(
      fullName: _asTrimmedString(map['full_name']),
      email: _asTrimmedString(map['email']),
      phone: _asTrimmedString(map['phone']),
      vehicleType: _asTrimmedString(map['vehicle_type']),
      plateNumber: _asTrimmedString(map['plate_number']),
      region: _asTrimmedString(map['region']),
      province: _asTrimmedString(map['province']),
      city: _asTrimmedString(map['city']),
      barangay: _asTrimmedString(map['barangay']),
      street: _asTrimmedString(map['street']),
      driversLicensePath: _asTrimmedString(map['drivers_license_path']),
      govIdPath: _asTrimmedString(map['gov_id_path']),
      status: _asInt(map['status']),
      updatedAt: _asDateTime(map['updated_at']),
    );
  }
}

class ZyntraSessionProfile {
  const ZyntraSessionProfile({
    required this.userId,
    required this.authUserId,
    required this.role,
    required this.email,
    this.firstName,
    this.lastName,
    this.phone,
    this.createdAt,
    this.updatedAt,
    this.sellerProfile,
    this.riderProfile,
    this.addressProfile,
  });

  final int userId;
  final String authUserId;
  final ZyntraUserRole role;
  final String email;
  final String? firstName;
  final String? lastName;
  final String? phone;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final ZyntraSellerProfile? sellerProfile;
  final ZyntraRiderProfile? riderProfile;
  final ZyntraAddressProfile? addressProfile;

  String get fullName {
    final value = [firstName, lastName]
        .whereType<String>()
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .join(' ')
        .trim();
    if (value.isNotEmpty) {
      return value;
    }
    if (riderProfile?.fullName case final riderName?) {
      return riderName;
    }
    return email;
  }

  String get initials {
    final seed = fullName.trim();
    if (seed.isEmpty) {
      return 'U';
    }
    final parts = seed.split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) {
      return 'U';
    }
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return '${parts.first.substring(0, 1)}${parts.last.substring(0, 1)}'.toUpperCase();
  }

  String get roleLabel => role.label;

  String get joinDateLabel => _formatDate(createdAt);

  String? get primaryLocation {
    if (role == ZyntraUserRole.seller) {
      return [sellerProfile?.city, sellerProfile?.province]
          .whereType<String>()
          .where((value) => value.isNotEmpty)
          .join(', ')
          .trim();
    }
    if (role == ZyntraUserRole.rider) {
      return [riderProfile?.city, riderProfile?.province]
          .whereType<String>()
          .where((value) => value.isNotEmpty)
          .join(', ')
          .trim();
    }
    return addressProfile?.formattedAddress;
  }
}

class ZyntraSessionController extends ChangeNotifier {
  ZyntraSessionController() {
    if (!ZyntraSupabaseConfig.isConfigured) {
      _status = ZyntraSessionStatus.unauthenticated;
      return;
    }

    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      unawaited(refresh());
    });
  }

  StreamSubscription<AuthState>? _authSubscription;
  ZyntraSessionStatus _status = ZyntraSessionStatus.loading;
  ZyntraSessionProfile? _profile;
  String? _message;
  bool _initialized = false;
  bool _preserveRestrictedStateOnNextSignOut = false;
  int _wishlistRevision = 0;
  int _orderRevision = 0;

  ZyntraSessionStatus get status => _status;
  ZyntraSessionProfile? get profile => _profile;
  String? get message => _message;
  bool get isLoading => _status == ZyntraSessionStatus.loading;
  bool get isAuthenticated => _status == ZyntraSessionStatus.authenticated && _profile != null;
  bool get isRestricted => _status == ZyntraSessionStatus.restricted;
  bool get isUnauthenticated => _status == ZyntraSessionStatus.unauthenticated;
  int get wishlistRevision => _wishlistRevision;
  int get orderRevision => _orderRevision;

  void notifyWishlistChanged() {
    _wishlistRevision += 1;
    notifyListeners();
  }

  void notifyOrdersChanged() {
    _orderRevision += 1;
    notifyListeners();
  }

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    await refresh();
  }

  Future<void> refresh() async {
    if (!ZyntraSupabaseConfig.isConfigured) {
      _setState(status: ZyntraSessionStatus.unauthenticated, profile: null);
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      if (_preserveRestrictedStateOnNextSignOut) {
        _preserveRestrictedStateOnNextSignOut = false;
        _setState(status: ZyntraSessionStatus.restricted, profile: null, message: _message);
        return;
      }

      _setState(status: ZyntraSessionStatus.unauthenticated, profile: null);
      return;
    }

    _setState(status: ZyntraSessionStatus.loading, profile: _profile);

    final fallbackRole = _resolveRoleFromAuth(user);
    final publicUser = await _fetchPublicUserWithRepair(user, fallbackRole: fallbackRole);
    if (publicUser == null) {
      debugPrint('ZyntraSession: unable to resolve public.users row for auth user ${user.id} (${user.email ?? 'no-email'}) with fallback role ${fallbackRole.label}.');
      if (fallbackRole == ZyntraUserRole.admin) {
        await _restrictSession('Admin accounts can only access the Zyntra website.');
        return;
      }

      final fallbackAccessMessage = _missingApprovalStatusMessage(fallbackRole);
      if (fallbackAccessMessage != null) {
        await _restrictSession(fallbackAccessMessage);
        return;
      }

      _setState(
        status: ZyntraSessionStatus.authenticated,
        profile: _buildFallbackProfile(user, fallbackRole),
        message: 'Your account is signed in. Some profile details are still syncing.',
      );
      return;
    }

    final role = ZyntraUserRole.fromId(_asInt(publicUser['role_id']));
    if (role == ZyntraUserRole.admin) {
      await _restrictSession('Admin accounts can only access the Zyntra website.');
      return;
    }

    final profile = await _buildProfile(user, publicUser, role);
    final accessMessage = _approvalAccessMessage(publicUser: publicUser, profile: profile);
    if (accessMessage != null) {
      await _restrictSession(accessMessage);
      return;
    }

    _setState(status: ZyntraSessionStatus.authenticated, profile: profile);
  }

  Future<void> signIn({required String email, required String password}) async {
    if (!ZyntraSupabaseConfig.isConfigured) {
      throw ZyntraSessionException(ZyntraSupabaseConfig.missingConfigurationMessage);
    }

    try {
      await Supabase.instance.client.auth.signInWithPassword(email: email, password: password);
      await refresh();
    } on AuthException {
      rethrow;
    } catch (_) {
      rethrow;
    }

    if (isRestricted) {
      throw ZyntraSessionException(message ?? 'Admin accounts can only access the Zyntra website.');
    }

    if (!isAuthenticated) {
      throw ZyntraSessionException(message ?? 'Unable to complete sign in right now.');
    }
  }

  Future<void> signOut() async {
    if (!ZyntraSupabaseConfig.isConfigured) {
      _setState(status: ZyntraSessionStatus.unauthenticated, profile: null);
      return;
    }

    await Supabase.instance.client.auth.signOut();
    _setState(status: ZyntraSessionStatus.unauthenticated, profile: null);
  }

  Future<void> _restrictSession(String message) async {
    _message = message;
    _preserveRestrictedStateOnNextSignOut = true;
    await Supabase.instance.client.auth.signOut();
    _setState(status: ZyntraSessionStatus.restricted, profile: null, message: message);
  }

  String? _missingApprovalStatusMessage(ZyntraUserRole role) {
    if (role == ZyntraUserRole.seller) {
      return 'We could not verify your seller approval status right now. Please try again shortly.';
    }
    if (role == ZyntraUserRole.rider) {
      return 'We could not verify your rider approval status right now. Please try again shortly.';
    }
    return null;
  }

  String? _approvalAccessMessage({
    required Map<String, dynamic> publicUser,
    required ZyntraSessionProfile profile,
  }) {
    final accountStatus = _asInt(publicUser['status']) ?? 1;
    if (accountStatus != 1) {
      return 'Your account is not active. Please contact support.';
    }

    if (profile.role == ZyntraUserRole.seller) {
      final sellerStatus = profile.sellerProfile?.status;
      if (sellerStatus == null) {
        return 'Seller account not properly set up. Please contact support.';
      }
      if (sellerStatus == 0) {
        return 'Your seller application is under review. We\'ll notify you once approved.';
      }
      if (sellerStatus == 2) {
        return 'Your seller application has been rejected. Please contact support for more information.';
      }
    }

    if (profile.role == ZyntraUserRole.rider) {
      final riderStatus = profile.riderProfile?.status;
      if (riderStatus == null) {
        return 'Rider account not properly set up. Please contact support.';
      }
      if (riderStatus == 0) {
        return 'Your rider application is under review. We\'ll notify you once approved.';
      }
      if (riderStatus == 2) {
        return 'Your rider application has been rejected. Please contact support for more information.';
      }
    }

    return null;
  }

  Future<Map<String, dynamic>?> _fetchPublicUser(User user) async {
    for (var attempt = 0; attempt < 4; attempt += 1) {
      final byAuthId = await _fetchFirstRow(
        table: 'users',
        filters: {'auth_user_id': user.id},
      );
      if (byAuthId != null) {
        return byAuthId;
      }

      if (user.email != null && user.email!.isNotEmpty) {
        final byEmail = await _fetchFirstRow(
          table: 'users',
          filters: {'email': user.email!},
          caseInsensitiveEmail: true,
        );
        if (byEmail != null) {
          return byEmail;
        }
      }

      if (attempt < 3) {
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }

    return null;
  }

  Future<Map<String, dynamic>?> _fetchPublicUserWithRepair(
    User user, {
    required ZyntraUserRole fallbackRole,
  }) async {
    final publicUser = await _fetchPublicUser(user);
    if (publicUser != null) {
      return publicUser;
    }

    if (fallbackRole != ZyntraUserRole.seller && fallbackRole != ZyntraUserRole.rider) {
      return null;
    }

    final repaired = await _attemptRoleSignupSync(user.id);
    if (!repaired) {
      return null;
    }

    return _fetchPublicUser(user);
  }

  Future<ZyntraSessionProfile> _buildProfile(
    User authUser,
    Map<String, dynamic> publicUser,
    ZyntraUserRole role,
  ) async {
    final userId = _asInt(publicUser['user_id']) ?? 0;

    Map<String, dynamic>? sellerRow = role == ZyntraUserRole.seller
        ? await _fetchFirstRow(table: 'seller_details', filters: {'user_id': userId})
        : null;

    Map<String, dynamic>? riderRow = role == ZyntraUserRole.rider
        ? await _fetchFirstRow(table: 'delivery_partners', filters: {'user_id': userId}) ??
            await _fetchFirstRow(
              table: 'delivery_partners',
              filters: {'email': authUser.email ?? ''},
              caseInsensitiveEmail: true,
            )
        : null;

    if (role == ZyntraUserRole.seller && sellerRow == null) {
      final repaired = await _attemptRoleSignupSync(authUser.id);
      if (repaired) {
        sellerRow = await _fetchFirstRow(table: 'seller_details', filters: {'user_id': userId});
      }
      if (sellerRow == null) {
        debugPrint('ZyntraSession: seller_details row is still missing for public user $userId (${authUser.email ?? 'no-email'}).');
      }
    }

    if (role == ZyntraUserRole.rider && riderRow == null) {
      final repaired = await _attemptRoleSignupSync(authUser.id);
      if (repaired) {
        riderRow = await _fetchFirstRow(table: 'delivery_partners', filters: {'user_id': userId}) ??
            await _fetchFirstRow(
              table: 'delivery_partners',
              filters: {'email': authUser.email ?? ''},
              caseInsensitiveEmail: true,
            );
      }
      if (riderRow == null) {
        debugPrint('ZyntraSession: delivery_partners row is still missing for public user $userId (${authUser.email ?? 'no-email'}).');
      }
    }

    final addressRow = role == ZyntraUserRole.buyer
        ? await _fetchFirstRow(
            table: 'addresses',
            filters: {'user_id': userId},
            orderBy: 'updated_at',
          )
        : null;
    final normalizedAddressRow = addressRow == null ? null : await _normalizeBuyerAddressRow(addressRow);

    return ZyntraSessionProfile(
      userId: userId,
      authUserId: authUser.id,
      role: role,
      email: _asTrimmedString(publicUser['email']) ?? authUser.email ?? 'Unknown user',
      firstName: _asTrimmedString(publicUser['firstname']),
      lastName: _asTrimmedString(publicUser['lastname']),
      phone: _asTrimmedString(publicUser['phone']),
      createdAt: _asDateTime(publicUser['created_at']),
      updatedAt: _asDateTime(publicUser['updated_at']),
      sellerProfile: sellerRow == null ? null : ZyntraSellerProfile.fromMap(sellerRow),
      riderProfile: riderRow == null ? null : ZyntraRiderProfile.fromMap(riderRow),
      addressProfile: normalizedAddressRow == null ? null : ZyntraAddressProfile.fromMap(normalizedAddressRow),
    );
  }

  Future<bool> _attemptRoleSignupSync(String authUserId) async {
    try {
      await Supabase.instance.client.rpc(
        'sync_role_signup_from_auth_user',
        params: {'p_auth_user_id': authUserId},
      );
      debugPrint('ZyntraSession: sync_role_signup_from_auth_user succeeded for $authUserId.');
      return true;
    } catch (error) {
      debugPrint('ZyntraSession: sync_role_signup_from_auth_user failed for $authUserId: $error');
      return false;
    }
  }

  Future<Map<String, dynamic>?> _fetchFirstRow({
    required String table,
    required Map<String, Object> filters,
    bool caseInsensitiveEmail = false,
    String? orderBy,
  }) async {
    try {
      dynamic query = Supabase.instance.client.from(table).select();

      filters.forEach((key, value) {
        if (caseInsensitiveEmail && key == 'email') {
          query = query.ilike(key, value.toString());
        } else {
          query = query.eq(key, value);
        }
      });

      if (orderBy != null) {
        query = query.order(orderBy, ascending: false);
      }

      final rows = await query.limit(1);
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        return Map<String, dynamic>.from(rows.first as Map);
      }
    } catch (error) {
      debugPrint('ZyntraSession: failed reading $table with filters $filters: $error');
      return null;
    }

    return null;
  }

  ZyntraUserRole _resolveRoleFromAuth(User user) {
    final metadata = user.userMetadata ?? const <String, dynamic>{};
    final signupType = _asTrimmedString(metadata['signup_type'])?.toLowerCase();
    if (signupType == 'seller') {
      return ZyntraUserRole.seller;
    }
    if (signupType == 'delivery') {
      return ZyntraUserRole.rider;
    }

    final roleId = _asInt(metadata['role_id']) ?? _asInt(user.appMetadata['role_id']);
    final resolved = ZyntraUserRole.fromId(roleId);
    return resolved == ZyntraUserRole.unknown ? ZyntraUserRole.buyer : resolved;
  }

  ZyntraSessionProfile _buildFallbackProfile(User user, ZyntraUserRole role) {
    final metadata = user.userMetadata ?? const <String, dynamic>{};
    final fullName = _asTrimmedString(metadata['full_name']);
    final firstName = _asTrimmedString(metadata['first_name']) ?? _firstNameFromFullName(fullName);
    final lastName = _asTrimmedString(metadata['last_name']) ?? _lastNameFromFullName(fullName);

    return ZyntraSessionProfile(
      userId: 0,
      authUserId: user.id,
      role: role,
      email: user.email ?? 'Unknown user',
      firstName: firstName,
      lastName: lastName,
      phone: _asTrimmedString(user.phone) ?? _asTrimmedString(metadata['phone']),
      createdAt: _asDateTime(user.createdAt),
      updatedAt: _asDateTime(user.updatedAt),
      sellerProfile: role == ZyntraUserRole.seller
          ? ZyntraSellerProfile(
              storeName: _asTrimmedString(metadata['store_name']),
              description: _asTrimmedString(metadata['store_description']),
              region: _asTrimmedString(metadata['region']),
              province: _asTrimmedString(metadata['province']),
              city: _asTrimmedString(metadata['city']),
              barangay: _asTrimmedString(metadata['barangay']),
              street: _asTrimmedString(metadata['street']),
              govIdPath: _asTrimmedString(metadata['gov_id_path']),
              businessPermitPath: _asTrimmedString(metadata['business_permit_path']),
            )
          : null,
      riderProfile: role == ZyntraUserRole.rider
          ? ZyntraRiderProfile(
              fullName: fullName,
              email: user.email,
              phone: _asTrimmedString(user.phone) ?? _asTrimmedString(metadata['phone']),
              vehicleType: _asTrimmedString(metadata['vehicle_type']),
              plateNumber: _asTrimmedString(metadata['plate_number']),
              region: _asTrimmedString(metadata['region']),
              province: _asTrimmedString(metadata['province']),
              city: _asTrimmedString(metadata['city']),
              barangay: _asTrimmedString(metadata['barangay']),
              street: _asTrimmedString(metadata['street']),
              driversLicensePath: _asTrimmedString(metadata['drivers_license_path']),
              govIdPath: _asTrimmedString(metadata['gov_id_path']),
            )
          : null,
      addressProfile: role == ZyntraUserRole.buyer
          ? ZyntraAddressProfile(
              region: _asTrimmedString(metadata['region']),
              province: _asTrimmedString(metadata['province']),
              cityMunicipality: _asTrimmedString(metadata['city']),
              barangay: _asTrimmedString(metadata['barangay']),
              street: _asTrimmedString(metadata['street']),
            )
          : null,
    );
  }

  void _setState({
    required ZyntraSessionStatus status,
    required ZyntraSessionProfile? profile,
    String? message,
  }) {
    _status = status;
    _profile = profile;
    _message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }
}

class ZyntraSessionScope extends InheritedNotifier<ZyntraSessionController> {
  const ZyntraSessionScope({
    super.key,
    required ZyntraSessionController controller,
    required super.child,
  }) : super(notifier: controller);

  static ZyntraSessionController watch(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ZyntraSessionScope>();
    assert(scope != null, 'ZyntraSessionScope not found in widget tree');
    return scope!.notifier!;
  }

  static ZyntraSessionController read(BuildContext context) {
    final scope = context.getElementForInheritedWidgetOfExactType<ZyntraSessionScope>()?.widget as ZyntraSessionScope?;
    assert(scope != null, 'ZyntraSessionScope not found in widget tree');
    return scope!.notifier!;
  }
}

Future<Map<String, dynamic>> _normalizeBuyerAddressRow(Map<String, dynamic> raw) async {
  final normalized = Map<String, dynamic>.from(raw);
  try {
    final addressData = await PhAddressService.load();
    final region = _findRegionByValue(addressData, normalized['region']);
    final province = _findProvinceByValue(addressData, normalized['province'], region: region);
    final city = _findCityByValue(addressData, normalized['city_municipality'], province: province, region: region);
    final barangay = _findBarangayByValue(addressData, normalized['barangay'], city: city, province: province, region: region);

    if (region != null) {
      normalized['region'] = region.name;
    }
    if (province != null) {
      normalized['province'] = province.name;
    }
    if (city != null) {
      normalized['city_municipality'] = city.name;
    }
    if (barangay != null) {
      normalized['barangay'] = barangay.name;
    }
  } catch (_) {
    return normalized;
  }
  return normalized;
}

PhRegion? _findRegionByValue(PhAddressData addressData, Object? raw) {
  final normalized = _normalizeAddressLookupValue(raw);
  if (normalized == null) {
    return null;
  }
  for (final region in addressData.regions) {
    if (_matchesAddressLookup(normalized, region.name, region.code)) {
      return region;
    }
  }
  return null;
}

PhProvince? _findProvinceByValue(
  PhAddressData addressData,
  Object? raw, {
  PhRegion? region,
}) {
  final normalized = _normalizeAddressLookupValue(raw);
  if (normalized == null) {
    return null;
  }
  final candidates = region == null ? addressData.provinces : addressData.provinces.where((province) => province.regionCode == region.code);
  for (final province in candidates) {
    if (_matchesAddressLookup(normalized, province.name, province.code)) {
      return province;
    }
  }
  return null;
}

PhCity? _findCityByValue(
  PhAddressData addressData,
  Object? raw, {
  PhProvince? province,
  PhRegion? region,
}) {
  final normalized = _normalizeAddressLookupValue(raw);
  if (normalized == null) {
    return null;
  }
  Iterable<PhCity> candidates = addressData.cities;
  if (province != null) {
    candidates = candidates.where((city) => city.provinceCode == province.code);
  }
  if (region != null) {
    candidates = candidates.where((city) => city.regionCode == region.code);
  }
  for (final city in candidates) {
    if (_matchesAddressLookup(normalized, city.name, city.code)) {
      return city;
    }
  }
  return null;
}

PhBarangay? _findBarangayByValue(
  PhAddressData addressData,
  Object? raw, {
  PhCity? city,
  PhProvince? province,
  PhRegion? region,
}) {
  final normalized = _normalizeAddressLookupValue(raw);
  if (normalized == null) {
    return null;
  }
  Iterable<PhBarangay> candidates = addressData.barangays;
  if (city != null) {
    candidates = candidates.where((barangay) => barangay.cityCode == city.code);
  }
  if (province != null) {
    candidates = candidates.where((barangay) => barangay.provinceCode == province.code);
  }
  if (region != null) {
    candidates = candidates.where((barangay) => barangay.regionCode == region.code);
  }
  for (final barangay in candidates) {
    if (_matchesAddressLookup(normalized, barangay.name, barangay.code)) {
      return barangay;
    }
  }
  return null;
}

String? _normalizeAddressLookupValue(Object? raw) {
  final value = _asTrimmedString(raw);
  if (value == null) {
    return null;
  }
  return value.toLowerCase();
}

bool _matchesAddressLookup(String normalized, String name, String code) {
  return normalized == name.trim().toLowerCase() || normalized == code.trim().toLowerCase();
}

String? _asTrimmedString(Object? value) {
  if (value == null) {
    return null;
  }

  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

int? _asInt(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return value;
  }
  return int.tryParse(value.toString());
}

DateTime? _asDateTime(Object? value) {
  if (value == null) {
    return null;
  }
  return DateTime.tryParse(value.toString());
}

String? _firstNameFromFullName(String? fullName) {
  if (fullName == null || fullName.trim().isEmpty) {
    return null;
  }

  final parts = fullName.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
  return parts.isEmpty ? null : parts.first;
}

String? _lastNameFromFullName(String? fullName) {
  if (fullName == null || fullName.trim().isEmpty) {
    return null;
  }

  final parts = fullName.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
  if (parts.length < 2) {
    return null;
  }
  return parts.sublist(1).join(' ');
}

String _formatDate(DateTime? value) {
  if (value == null) {
    return '—';
  }

  const monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final month = monthNames[value.month - 1];
  final day = value.day.toString().padLeft(2, '0');
  return '$month $day, ${value.year}';
}
