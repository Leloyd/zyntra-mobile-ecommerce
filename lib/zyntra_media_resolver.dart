import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/supabase_config.dart';

class ZyntraMediaResolver {
  const ZyntraMediaResolver._();

  static const _bucketName = 'zyntra-uploads';

  static String? resolveDeliveryProof(Object? value) {
    final attachment = (value ?? '').toString().trim();
    if (attachment.isEmpty) {
      return null;
    }

    if (attachment.startsWith('http://') || attachment.startsWith('https://')) {
      return attachment;
    }

    final cleanPath = attachment.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final normalizedProjectUrl = ZyntraSupabaseConfig.projectUrl.trim().replaceFirst(RegExp(r'/+$'), '');

    if (cleanPath.startsWith('storage/v1/object/public/zyntra-uploads/')) {
      if (normalizedProjectUrl.isEmpty) {
        return null;
      }
      return '$normalizedProjectUrl/$cleanPath';
    }

    if (cleanPath.startsWith('zyntra-uploads/')) {
      final objectPath = cleanPath.substring('zyntra-uploads/'.length);
      return _resolveSupabasePublicObjectUrl(objectPath, normalizedProjectUrl: normalizedProjectUrl);
    }

    if (cleanPath.startsWith('delivery_proofs/')) {
      return _resolveSupabasePublicObjectUrl(cleanPath, normalizedProjectUrl: normalizedProjectUrl) ??
          _resolveLegacyWebsiteUrl('uploads/$cleanPath');
    }

    if (cleanPath.startsWith('uploads/delivery_proofs/')) {
      final objectPath = cleanPath.substring('uploads/'.length);
      return _resolveSupabasePublicObjectUrl(objectPath, normalizedProjectUrl: normalizedProjectUrl) ??
          _resolveLegacyWebsiteUrl(cleanPath);
    }

    final baseUrl = ZyntraSupabaseConfig.normalizedWebsiteUrl;
    if (baseUrl == null) {
      return null;
    }

    if (cleanPath.startsWith('static/')) {
      return '$baseUrl/$cleanPath';
    }
    if (cleanPath.startsWith('uploads/')) {
      return '$baseUrl/static/$cleanPath';
    }
    return '$baseUrl/static/uploads/$cleanPath';
  }

  static String? resolveProductAttachment(Object? value) {
    final attachment = (value ?? '').toString().trim();
    if (attachment.isEmpty || attachment == 'no-image.jpg') {
      return null;
    }

    if (attachment.startsWith('http://') || attachment.startsWith('https://')) {
      return attachment;
    }

    final cleanPath = attachment.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final normalizedProjectUrl = ZyntraSupabaseConfig.projectUrl.trim().replaceFirst(RegExp(r'/+$'), '');

    if (cleanPath.startsWith('storage/v1/object/public/zyntra-uploads/')) {
      if (normalizedProjectUrl.isEmpty) {
        return null;
      }
      return '$normalizedProjectUrl/$cleanPath';
    }

    if (cleanPath.startsWith('zyntra-uploads/')) {
      final objectPath = cleanPath.substring('zyntra-uploads/'.length);
      return _resolveSupabasePublicObjectUrl(objectPath, normalizedProjectUrl: normalizedProjectUrl);
    }

    if (cleanPath.startsWith('product_images/')) {
      return _resolveSupabasePublicObjectUrl(cleanPath, normalizedProjectUrl: normalizedProjectUrl);
    }

    if (cleanPath.startsWith('products/')) {
      return _resolveSupabasePublicObjectUrl(cleanPath, normalizedProjectUrl: normalizedProjectUrl);
    }

    if (cleanPath.startsWith('uploads/products/')) {
      final objectPath = cleanPath.substring('uploads/'.length);
      return _resolveSupabasePublicObjectUrl(objectPath, normalizedProjectUrl: normalizedProjectUrl) ??
          _resolveLegacyWebsiteUrl(cleanPath);
    }

    if (RegExp(r'^\d+/\d+/.+').hasMatch(cleanPath)) {
      return _resolveSupabasePublicObjectUrl(cleanPath, normalizedProjectUrl: normalizedProjectUrl);
    }

    final baseUrl = ZyntraSupabaseConfig.normalizedWebsiteUrl;
    if (baseUrl == null) {
      return null;
    }

    if (cleanPath.startsWith('static/')) {
      return '$baseUrl/$cleanPath';
    }
    if (cleanPath.startsWith('images/')) {
      return '$baseUrl/static/$cleanPath';
    }
    if (cleanPath.startsWith('uploads/')) {
      return '$baseUrl/static/$cleanPath';
    }
    if (cleanPath.startsWith('products/')) {
      return '$baseUrl/static/uploads/$cleanPath';
    }
    return '$baseUrl/static/uploads/products/$cleanPath';
  }

  static String? _resolveLegacyWebsiteUrl(String cleanPath) {
    final baseUrl = ZyntraSupabaseConfig.normalizedWebsiteUrl;
    if (baseUrl == null) {
      return null;
    }

    if (cleanPath.startsWith('static/')) {
      return '$baseUrl/$cleanPath';
    }
    if (cleanPath.startsWith('images/')) {
      return '$baseUrl/static/$cleanPath';
    }
    if (cleanPath.startsWith('uploads/')) {
      return '$baseUrl/static/$cleanPath';
    }
    if (cleanPath.startsWith('products/')) {
      return '$baseUrl/static/uploads/$cleanPath';
    }
    return '$baseUrl/static/uploads/products/$cleanPath';
  }

  static String? _resolveSupabasePublicObjectUrl(
    String objectPath, {
    required String normalizedProjectUrl,
  }) {
    if (normalizedProjectUrl.isEmpty) {
      return null;
    }

    final encodedPath = objectPath
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    if (encodedPath.isEmpty) {
      return null;
    }

    return '$normalizedProjectUrl/storage/v1/object/public/zyntra-uploads/$encodedPath';
  }

  static Future<String?> resolveProductAttachmentForDisplay(
    Object? value, {
    int expiresInSeconds = 3600,
  }) async {
    final attachment = (value ?? '').toString().trim();
    if (attachment.isEmpty || attachment == 'no-image.jpg') {
      return null;
    }

    final objectPath = _extractSupabaseObjectPath(attachment);
    if (objectPath != null) {
      final signedUrl = await _createSignedUrl(
        objectPath,
        expiresInSeconds: expiresInSeconds,
      );
      if (signedUrl != null && signedUrl.isNotEmpty) {
        return signedUrl;
      }
    }

    return resolveProductAttachment(value);
  }

  static Future<String?> resolveDeliveryProofForDisplay(
    Object? value, {
    int expiresInSeconds = 3600,
  }) async {
    final attachment = (value ?? '').toString().trim();
    if (attachment.isEmpty) {
      return null;
    }

    final objectPath = _extractSupabaseObjectPath(attachment);
    if (objectPath != null) {
      final signedUrl = await _createSignedUrl(
        objectPath,
        expiresInSeconds: expiresInSeconds,
      );
      if (signedUrl != null && signedUrl.isNotEmpty) {
        return signedUrl;
      }
    }

    return resolveDeliveryProof(value);
  }

  static String? _extractSupabaseObjectPath(String attachment) {
    if (attachment.startsWith('http://') || attachment.startsWith('https://')) {
      final uri = Uri.tryParse(attachment);
      final path = uri?.path ?? '';
      final publicMatch = RegExp(r'/storage/v1/object/public/zyntra-uploads/(.+)$').firstMatch(path);
      if (publicMatch != null) {
        return Uri.decodeComponent(publicMatch.group(1) ?? '');
      }
      final signedMatch = RegExp(r'/storage/v1/object/sign/zyntra-uploads/(.+)$').firstMatch(path);
      if (signedMatch != null) {
        return Uri.decodeComponent(signedMatch.group(1) ?? '');
      }
      return null;
    }

    final cleanPath = attachment.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (cleanPath.startsWith('storage/v1/object/public/zyntra-uploads/')) {
      return cleanPath.substring('storage/v1/object/public/zyntra-uploads/'.length);
    }
    if (cleanPath.startsWith('storage/v1/object/sign/zyntra-uploads/')) {
      return cleanPath.substring('storage/v1/object/sign/zyntra-uploads/'.length);
    }
    if (cleanPath.startsWith('zyntra-uploads/')) {
      return cleanPath.substring('zyntra-uploads/'.length);
    }
    if (cleanPath.startsWith('product_images/') || cleanPath.startsWith('products/') || cleanPath.startsWith('delivery_proofs/')) {
      return cleanPath;
    }
    if (cleanPath.startsWith('uploads/products/')) {
      return cleanPath.substring('uploads/'.length);
    }
    if (cleanPath.startsWith('uploads/delivery_proofs/')) {
      return cleanPath.substring('uploads/'.length);
    }
    if (RegExp(r'^\d+/\d+/.+').hasMatch(cleanPath)) {
      return cleanPath;
    }
    return null;
  }

  static Future<String?> _createSignedUrl(
    String objectPath, {
    required int expiresInSeconds,
  }) async {
    try {
      final signedUrl = await Supabase.instance.client.storage
          .from(_bucketName)
          .createSignedUrl(objectPath, expiresInSeconds);
      final normalizedSignedUrl = signedUrl.trim();
      if (normalizedSignedUrl.isNotEmpty) {
        return normalizedSignedUrl;
      }
    } catch (_) {}

    final normalizedProjectUrl = ZyntraSupabaseConfig.projectUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    return _resolveSupabasePublicObjectUrl(
      objectPath,
      normalizedProjectUrl: normalizedProjectUrl,
    );
  }
}
