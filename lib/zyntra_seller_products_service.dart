import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/zyntra_media_resolver.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraSellerProductImageSelection {
  const ZyntraSellerProductImageSelection({
    required this.fileName,
    required this.bytes,
    required this.mimeType,
  });

  final String fileName;
  final Uint8List bytes;
  final String mimeType;

  String get extension {
    final segments = fileName.split('.');
    return segments.length > 1 ? segments.last.toLowerCase() : '';
  }
}

class ZyntraSellerProductCategory {
  const ZyntraSellerProductCategory({
    required this.id,
    required this.name,
  });

  final int id;
  final String name;
}

class ZyntraSellerProductRecord {
  const ZyntraSellerProductRecord({
    required this.productId,
    required this.sellerId,
    required this.categoryId,
    required this.categoryName,
    required this.productName,
    required this.description,
    required this.price,
    required this.quantity,
    required this.variantType,
    required this.variantValues,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.imageUrls,
  });

  final int productId;
  final int sellerId;
  final int? categoryId;
  final String categoryName;
  final String productName;
  final String description;
  final double price;
  final int quantity;
  final String variantType;
  final String variantValues;
  final int status;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final List<String> imageUrls;

  bool get isArchived => status == 2;
  bool get isActive => !isArchived;
  bool get isLowStock => quantity < 5;
  String? get coverImageUrl => imageUrls.isEmpty ? null : imageUrls.first;

  List<String> get variantOptions => variantValues
      .split(',')
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toList();
}

class ZyntraSellerProductDraft {
  const ZyntraSellerProductDraft({
    required this.productName,
    required this.categoryId,
    required this.description,
    required this.price,
    required this.quantity,
    required this.variantType,
    required this.variantValues,
    required this.images,
  });

  final String productName;
  final int categoryId;
  final String description;
  final double price;
  final int quantity;
  final String variantType;
  final String variantValues;
  final List<ZyntraSellerProductImageSelection> images;
}

class ZyntraSellerProductData {
  const ZyntraSellerProductData({
    required this.profile,
    required this.notice,
    required this.products,
    required this.categories,
  });

  factory ZyntraSellerProductData.empty({
    required ZyntraSessionProfile profile,
    required String notice,
  }) {
    return ZyntraSellerProductData(
      profile: profile,
      notice: notice,
      products: const <ZyntraSellerProductRecord>[],
      categories: const <ZyntraSellerProductCategory>[],
    );
  }

  final ZyntraSessionProfile profile;
  final String? notice;
  final List<ZyntraSellerProductRecord> products;
  final List<ZyntraSellerProductCategory> categories;

  int get totalProducts => products.length;
  int get activeProducts => products.where((product) => product.isActive).length;
  int get archivedProducts => products.where((product) => product.isArchived).length;
  int get lowStockProducts => products.where((product) => product.isLowStock).length;
  int get totalUnits => products.fold<int>(0, (sum, product) => sum + product.quantity);
}

class ZyntraSellerProductsService {
  const ZyntraSellerProductsService._();

  static const _bucketName = 'zyntra-uploads';
  static const _allowedImageExtensions = {'png', 'jpg', 'jpeg', 'webp', 'gif'};

  static Future<List<ZyntraSellerProductImageSelection>> pickImages() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowMultiple: true,
      withData: true,
      allowedExtensions: _allowedImageExtensions.toList(),
    );

    if (result == null || result.files.isEmpty) {
      return const <ZyntraSellerProductImageSelection>[];
    }

    final selections = <ZyntraSellerProductImageSelection>[];
    for (final file in result.files) {
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        continue;
      }
      final extension = file.extension?.toLowerCase() ?? '';
      if (!_allowedImageExtensions.contains(extension)) {
        throw const ZyntraSellerProductsException('Only PNG, JPG, JPEG, WEBP, and GIF images are allowed.');
      }
      selections.add(
        ZyntraSellerProductImageSelection(
          fileName: file.name,
          bytes: bytes,
          mimeType: _mimeTypeForExtension(extension),
        ),
      );
    }

    return selections;
  }

  static Future<ZyntraSellerProductData> load(ZyntraSessionProfile profile) async {
    if (profile.userId <= 0) {
      return ZyntraSellerProductData.empty(
        profile: profile,
        notice: 'Your seller catalog is still syncing. Product tools will appear once your records are ready.',
      );
    }

    final client = Supabase.instance.client;
    String? notice;
    List<Map<String, dynamic>> productRows = const [];
    List<Map<String, dynamic>> categoryRows = const [];
    List<Map<String, dynamic>> attachmentRows = const [];

    try {
      final rows = await client
          .from('products')
          .select('product_id, user_id, category_id, product_name, description, price, qty, variant_type, variant_values, created_at, updated_at, status')
          .eq('user_id', profile.userId)
          .order('updated_at', ascending: false);
      productRows = _mapRows(rows);
    } catch (_) {
      return ZyntraSellerProductData.empty(
        profile: profile,
        notice: 'Live seller product data is unavailable right now.',
      );
    }

    try {
      final rows = await client
          .from('categories')
          .select('category_id, category_name')
          .eq('status', 1)
          .order('category_name', ascending: true);
      categoryRows = _mapRows(rows);
    } catch (_) {
      notice = 'Category options are unavailable right now.';
    }

    final productIds = productRows.map((row) => _asInt(row['product_id'])).where((value) => value > 0).toList();
    if (productIds.isNotEmpty) {
      try {
        final rows = await client
            .from('product_attachments')
            .select('product_id, attachment, created_at')
            .eq('status', 1)
            .inFilter('product_id', productIds)
            .order('created_at', ascending: true);
        attachmentRows = _mapRows(rows);
      } catch (_) {
        notice ??= 'Some product media is unavailable in the mobile view right now.';
      }
    }

    final categories = categoryRows
        .map(
          (row) => ZyntraSellerProductCategory(
            id: _asInt(row['category_id']),
            name: (row['category_name'] ?? 'Category').toString(),
          ),
        )
        .where((category) => category.id > 0)
        .toList();

    final categoryById = <int, ZyntraSellerProductCategory>{
      for (final category in categories) category.id: category,
    };

    final attachmentsByProduct = <int, List<String>>{};
    for (final row in attachmentRows) {
      final productId = _asInt(row['product_id']);
      final imageUrl = _normalizeAttachment(row['attachment']);
      if (productId <= 0 || imageUrl == null) {
        continue;
      }
      attachmentsByProduct.putIfAbsent(productId, () => <String>[]).add(imageUrl);
    }

    final products = productRows
        .map(
          (row) {
            final productId = _asInt(row['product_id']);
            final categoryId = _asNullableInt(row['category_id']);
            final categoryName = categoryId != null && categoryById.containsKey(categoryId)
                ? categoryById[categoryId]!.name
                : 'Uncategorized';
            return ZyntraSellerProductRecord(
              productId: productId,
              sellerId: _asInt(row['user_id']),
              categoryId: categoryId,
              categoryName: categoryName,
              productName: (row['product_name'] ?? 'Unnamed product').toString(),
              description: (row['description'] ?? '').toString(),
              price: _asDouble(row['price']),
              quantity: _asInt(row['qty']),
              variantType: _normalizeVariantType((row['variant_type'] ?? 'none').toString()),
              variantValues: (row['variant_values'] ?? '').toString(),
              status: _asInt(row['status']),
              createdAt: _asDateTime(row['created_at']),
              updatedAt: _asDateTime(row['updated_at']),
              imageUrls: attachmentsByProduct[productId] ?? const <String>[],
            );
          },
        )
        .toList();

    return ZyntraSellerProductData(
      profile: profile,
      notice: notice,
      products: products,
      categories: categories,
    );
  }

  static Future<String?> createProduct({
    required ZyntraSessionProfile profile,
    required ZyntraSellerProductDraft draft,
  }) async {
    final client = Supabase.instance.client;
    final inserted = await client
        .from('products')
        .insert({
          'user_id': profile.userId,
          'category_id': draft.categoryId,
          'product_name': draft.productName.trim(),
          'description': draft.description.trim(),
          'price': draft.price,
          'qty': draft.quantity,
          'variant_type': _normalizeVariantType(draft.variantType),
          'variant_values': _normalizeVariantType(draft.variantType) == 'none' ? null : _normalizeVariantValues(draft.variantValues),
          'status': 1,
        })
        .select('product_id')
        .single();

    final productId = _asInt(inserted['product_id']);
    if (productId <= 0) {
      throw const ZyntraSellerProductsException('Unable to create the product right now.');
    }

    if (draft.images.isEmpty) {
      return null;
    }

    final uploadResult = await _uploadImages(
      productId: productId,
      sellerId: profile.userId,
      images: draft.images,
    );
    if (uploadResult.uploadedCount == 0) {
      return 'Product created, but the selected images could not be attached${uploadResult.failureSuffix}.';
    }
    if (uploadResult.uploadedCount < draft.images.length) {
      return 'Product created, but only some images were attached${uploadResult.failureSuffix}.';
    }

    return null;
  }

  static Future<String?> updateProduct({
    required ZyntraSessionProfile profile,
    required int productId,
    required ZyntraSellerProductDraft draft,
  }) async {
    final client = Supabase.instance.client;
    await client
        .from('products')
        .update({
          'category_id': draft.categoryId,
          'product_name': draft.productName.trim(),
          'description': draft.description.trim(),
          'price': draft.price,
          'qty': draft.quantity,
          'variant_type': _normalizeVariantType(draft.variantType),
          'variant_values': _normalizeVariantType(draft.variantType) == 'none' ? null : _normalizeVariantValues(draft.variantValues),
        })
        .eq('product_id', productId)
        .eq('user_id', profile.userId);

    if (draft.images.isEmpty) {
      return null;
    }

    final uploadResult = await _uploadImages(
      productId: productId,
      sellerId: profile.userId,
      images: draft.images,
    );
    if (uploadResult.uploadedCount == 0) {
      return 'Product updated, but the selected images could not be attached${uploadResult.failureSuffix}.';
    }
    if (uploadResult.uploadedCount < draft.images.length) {
      return 'Product updated, but only some images were attached${uploadResult.failureSuffix}.';
    }

    return null;
  }

  static Future<void> setProductArchived({
    required ZyntraSessionProfile profile,
    required int productId,
    required bool archived,
  }) async {
    await Supabase.instance.client
        .from('products')
        .update({'status': archived ? 2 : 1})
        .eq('product_id', productId)
        .eq('user_id', profile.userId);
  }

  static Future<_ProductImageUploadResult> _uploadImages({
    required int productId,
    required int sellerId,
    required List<ZyntraSellerProductImageSelection> images,
  }) async {
    final client = Supabase.instance.client;
    var uploadedCount = 0;
    String? firstFailure;

    for (final image in images) {
      final safeFileName = _sanitizeStorageFileName(image.fileName, fallbackExtension: image.extension);
      final objectPath = 'products/$sellerId/$productId/${DateTime.now().microsecondsSinceEpoch}_$safeFileName';
      var objectUploaded = false;

      try {
        await client.storage.from(_bucketName).uploadBinary(
              objectPath,
              image.bytes,
              fileOptions: FileOptions(
                upsert: false,
                contentType: image.mimeType,
              ),
            );
        objectUploaded = true;
        final publicUrl = client.storage.from(_bucketName).getPublicUrl(objectPath);
        await client.from('product_attachments').insert({
          'product_id': productId,
          'attachment': publicUrl,
          'status': 1,
        });
        uploadedCount += 1;
      } on StorageException catch (error) {
        firstFailure ??= error.message;
      } on PostgrestException catch (error) {
        firstFailure ??= error.message;
        if (objectUploaded) {
          try {
            await client.storage.from(_bucketName).remove([objectPath]);
          } catch (_) {}
        }
      } catch (error) {
        firstFailure ??= error.toString();
        if (objectUploaded) {
          try {
            await client.storage.from(_bucketName).remove([objectPath]);
          } catch (_) {}
        }
      }
    }

    return _ProductImageUploadResult(uploadedCount: uploadedCount, firstFailure: firstFailure);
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
      default:
        return 'application/octet-stream';
    }
  }

  static String _sanitizeStorageFileName(String fileName, {required String fallbackExtension}) {
    final trimmed = fileName.trim();
    final dotIndex = trimmed.lastIndexOf('.');
    final rawName = dotIndex > 0 ? trimmed.substring(0, dotIndex) : trimmed;
    final rawExtension = dotIndex > 0 ? trimmed.substring(dotIndex + 1) : fallbackExtension;

    final safeName = rawName
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeExtension = rawExtension
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');

    final resolvedName = safeName.isEmpty ? 'image' : safeName;
    if (safeExtension.isEmpty) {
      return resolvedName;
    }
    return '$resolvedName.$safeExtension';
  }
}

class _ProductImageUploadResult {
  const _ProductImageUploadResult({required this.uploadedCount, required this.firstFailure});

  final int uploadedCount;
  final String? firstFailure;

  String get failureSuffix {
    final message = firstFailure?.trim();
    if (message == null || message.isEmpty) {
      return '';
    }
    return ': $message';
  }
}

class ZyntraSellerProductsException implements Exception {
  const ZyntraSellerProductsException(this.message);

  final String message;

  @override
  String toString() => message;
}

List<Map<String, dynamic>> _mapRows(dynamic rows) {
  return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const [];
}

int _asInt(Object? value) => value is int ? value : int.tryParse('${value ?? ''}') ?? 0;

int? _asNullableInt(Object? value) {
  final parsed = int.tryParse('${value ?? ''}');
  return parsed == null || parsed <= 0 ? null : parsed;
}

double _asDouble(Object? value) => value is num ? value.toDouble() : double.tryParse('${value ?? ''}') ?? 0;

DateTime? _asDateTime(Object? value) => value == null ? null : DateTime.tryParse(value.toString());

String _normalizeVariantType(String value) {
  final normalized = value.trim().toLowerCase();
  if (normalized == 'sizes' || normalized == 'colors') {
    return normalized;
  }
  return 'none';
}

String? _normalizeVariantValues(String raw) {
  final values = raw
      .split(',')
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toList();
  if (values.isEmpty) {
    return null;
  }
  return values.join(', ');
}

String? _normalizeAttachment(Object? value) {
  return ZyntraMediaResolver.resolveProductAttachment(value);
}
