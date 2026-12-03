import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PhRegion {
  const PhRegion({required this.code, required this.name});

  final String code;
  final String name;
}

class PhProvince {
  const PhProvince({required this.code, required this.name, required this.regionCode});

  final String code;
  final String name;
  final String regionCode;
}

class PhCity {
  const PhCity({required this.code, required this.name, required this.provinceCode, required this.regionCode});

  final String code;
  final String name;
  final String provinceCode;
  final String regionCode;
}

class PhBarangay {
  const PhBarangay({required this.code, required this.name, required this.cityCode, required this.provinceCode, required this.regionCode});

  final String code;
  final String name;
  final String cityCode;
  final String provinceCode;
  final String regionCode;
}

class PhAddressData {
  const PhAddressData({
    required this.regions,
    required this.provinces,
    required this.cities,
    required this.barangays,
  });

  final List<PhRegion> regions;
  final List<PhProvince> provinces;
  final List<PhCity> cities;
  final List<PhBarangay> barangays;

  List<PhProvince> provincesForRegion(String regionCode) {
    final values = provinces.where((province) => province.regionCode == regionCode).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return values;
  }

  List<PhCity> citiesForProvince(String provinceCode) {
    final values = cities.where((city) => city.provinceCode == provinceCode).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return values;
  }

  List<PhBarangay> barangaysForCity(String cityCode) {
    final values = barangays.where((barangay) => barangay.cityCode == cityCode).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return values;
  }
}

class PhAddressService {
  const PhAddressService._();

  static PhAddressData? _cache;

  static Future<PhAddressData> load() async {
    if (_cache != null) {
      return _cache!;
    }

    final regionRaw = await rootBundle.loadString('Zyntra/static/ph-json/region.json');
    final provinceRaw = await rootBundle.loadString('Zyntra/static/ph-json/province.json');
    final cityRaw = await rootBundle.loadString('Zyntra/static/ph-json/city.json');
    final barangayRaw = await rootBundle.loadString('Zyntra/static/ph-json/barangay.json');

    final decoded = await compute(
      _decodePhAddressData,
      <String, String>{
        'regions': regionRaw,
        'provinces': provinceRaw,
        'cities': cityRaw,
        'barangays': barangayRaw,
      },
    );

    _cache = decoded;
    return decoded;
  }
}

PhAddressData _decodePhAddressData(Map<String, String> raw) {
  List<dynamic> decodeList(String key) => jsonDecode(raw[key]!) as List<dynamic>;

  final regions = decodeList('regions')
      .map(
        (item) => PhRegion(
          code: item['region_code'] as String,
          name: item['region_name'] as String,
        ),
      )
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));

  final provinces = decodeList('provinces')
      .map(
        (item) => PhProvince(
          code: item['province_code'] as String,
          name: item['province_name'] as String,
          regionCode: item['region_code'] as String,
        ),
      )
      .toList();

  final cities = decodeList('cities')
      .map(
        (item) => PhCity(
          code: item['city_code'] as String,
          name: item['city_name'] as String,
          provinceCode: item['province_code'] as String,
          regionCode: item['region_desc'] as String,
        ),
      )
      .toList();

  final barangays = decodeList('barangays')
      .map(
        (item) => PhBarangay(
          code: item['brgy_code'] as String,
          name: item['brgy_name'] as String,
          cityCode: item['city_code'] as String,
          provinceCode: item['province_code'] as String,
          regionCode: item['region_code'] as String,
        ),
      )
      .toList();

  return PhAddressData(
    regions: regions,
    provinces: provinces,
    cities: cities,
    barangays: barangays,
  );
}
