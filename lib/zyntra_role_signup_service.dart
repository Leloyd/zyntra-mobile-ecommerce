import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ZyntraPickedDocument {
  const ZyntraPickedDocument({
    required this.fileName,
    required this.bytes,
    required this.mimeType,
  });

  final String fileName;
  final Uint8List bytes;
  final String mimeType;

  String get extension {
    final parts = fileName.split('.');
    return parts.length > 1 ? parts.last.toLowerCase() : '';
  }
}

class ZyntraRoleSignupPayload {
  const ZyntraRoleSignupPayload({
    required this.email,
    required this.password,
    required this.firstName,
    required this.lastName,
    required this.fullName,
    required this.phone,
    required this.signupType,
    required this.region,
    required this.province,
    required this.city,
    required this.barangay,
    required this.street,
    required this.primaryDocument,
    this.secondaryDocument,
    this.storeName,
    this.storeDescription,
    this.vehicleType,
    this.plateNumber,
  });

  final String email;
  final String password;
  final String firstName;
  final String lastName;
  final String fullName;
  final String phone;
  final String signupType;
  final String region;
  final String province;
  final String city;
  final String barangay;
  final String street;
  final ZyntraPickedDocument primaryDocument;
  final ZyntraPickedDocument? secondaryDocument;
  final String? storeName;
  final String? storeDescription;
  final String? vehicleType;
  final String? plateNumber;
}

class ZyntraRoleSignupResult {
  const ZyntraRoleSignupResult({
    required this.message,
    required this.requiresEmailConfirmation,
  });

  final String message;
  final bool requiresEmailConfirmation;
}

class ZyntraRoleSignupService {
  const ZyntraRoleSignupService._();

  static const _bucketName = 'zyntra-uploads';
  static const _allowedExtensions = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'pdf'};

  static Future<ZyntraPickedDocument?> pickDocument() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowMultiple: false,
      withData: true,
      allowedExtensions: _allowedExtensions.toList(),
    );

    if (result == null || result.files.isEmpty) {
      return null;
    }

    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw const ZyntraRoleSignupException('Unable to read the selected file. Please try another document.');
    }

    final name = file.name;
    final extension = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (!_allowedExtensions.contains(extension)) {
      throw const ZyntraRoleSignupException('Only PNG, JPG, JPEG, WEBP, GIF, and PDF files are allowed.');
    }

    return ZyntraPickedDocument(
      fileName: name,
      bytes: bytes,
      mimeType: _mimeTypeForExtension(extension),
    );
  }

  static Future<ZyntraRoleSignupResult> submit(ZyntraRoleSignupPayload payload) async {
    final primaryDocumentUrl = await _uploadDocument(
      folder: payload.signupType == 'seller' ? 'seller_documents' : 'delivery_documents',
      document: payload.primaryDocument,
    );

    final secondaryDocumentUrl = payload.secondaryDocument == null
        ? null
        : await _uploadDocument(
            folder: payload.signupType == 'seller' ? 'seller_documents' : 'delivery_documents',
            document: payload.secondaryDocument!,
          );

    final response = await Supabase.instance.client.auth.signUp(
      email: payload.email,
      password: payload.password,
      data: {
        'first_name': payload.firstName,
        'last_name': payload.lastName,
        'full_name': payload.fullName,
        'phone': payload.phone,
        'signup_type': payload.signupType,
        'region': payload.region,
        'province': payload.province,
        'city': payload.city,
        'barangay': payload.barangay,
        'street': payload.street,
        if (payload.signupType == 'seller') ...{
          'role_id': 3,
          'store_name': payload.storeName,
          'store_description': payload.storeDescription,
          'gov_id_path': primaryDocumentUrl,
          'business_permit_path': secondaryDocumentUrl,
        } else ...{
          'role_id': 4,
          'vehicle_type': payload.vehicleType,
          'plate_number': payload.plateNumber,
          'drivers_license_path': primaryDocumentUrl,
          'gov_id_path': secondaryDocumentUrl,
        },
      },
    );

    final requiresEmailConfirmation = response.session == null;
    return ZyntraRoleSignupResult(
      message: requiresEmailConfirmation
          ? 'Application submitted. Please check your email and confirm your Supabase account before logging in.'
          : 'Application submitted successfully. You are now signed in.',
      requiresEmailConfirmation: requiresEmailConfirmation,
    );
  }

  static Future<String> _uploadDocument({
    required String folder,
    required ZyntraPickedDocument document,
  }) async {
    final objectPath = '$folder/${DateTime.now().microsecondsSinceEpoch}_${document.fileName.replaceAll(' ', '_')}';

    try {
      await Supabase.instance.client.storage.from(_bucketName).uploadBinary(
            objectPath,
            document.bytes,
            fileOptions: FileOptions(
              upsert: false,
              contentType: document.mimeType,
            ),
          );
      return Supabase.instance.client.storage.from(_bucketName).getPublicUrl(objectPath);
    } on StorageException catch (error) {
      throw ZyntraRoleSignupException(error.message);
    } catch (_) {
      throw const ZyntraRoleSignupException('Unable to upload the selected document right now.');
    }
  }

  static String _mimeTypeForExtension(String extension) {
    switch (extension) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'pdf':
        return 'application/pdf';
      default:
        return 'application/octet-stream';
    }
  }
}

class ZyntraRoleSignupException implements Exception {
  const ZyntraRoleSignupException(this.message);

  final String message;

  @override
  String toString() => message;
}
