import 'package:flutter/material.dart';
import 'package:zyntra/zyntra_seller_products_service.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraSellerProductsPage extends StatefulWidget {
  const ZyntraSellerProductsPage({super.key});

  @override
  State<ZyntraSellerProductsPage> createState() => _ZyntraSellerProductsPageState();
}

class _ZyntraSellerProductsPageState extends State<ZyntraSellerProductsPage> {
  Future<ZyntraSellerProductData>? _productsFuture;
  int? _boundUserId;
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _busyProductIds = <int>{};
  bool _isSubmitting = false;
  String _searchQuery = '';
  _SellerProductFilter _selectedFilter = _SellerProductFilter.all;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final profile = ZyntraSessionScope.watch(context).profile;
    final userId = profile?.userId;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    if (_productsFuture == null || _boundUserId != userId) {
      _boundUserId = userId;
      _productsFuture = ZyntraSellerProductsService.load(profile);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }
    setState(() {
      _productsFuture = ZyntraSellerProductsService.load(profile);
    });
    await _productsFuture;
  }

  Future<void> _openCreateSheet(ZyntraSellerProductData data) async {
    if (_isSubmitting) {
      return;
    }
    final draft = await _showEditorSheet(categories: data.categories);
    if (draft == null) {
      return;
    }
    await _createProduct(draft);
  }

  Future<void> _openEditSheet(ZyntraSellerProductData data, ZyntraSellerProductRecord product) async {
    if (_isSubmitting || _busyProductIds.contains(product.productId)) {
      return;
    }
    final draft = await _showEditorSheet(categories: data.categories, product: product);
    if (draft == null) {
      return;
    }
    await _updateProduct(product, draft);
  }

  Future<ZyntraSellerProductDraft?> _showEditorSheet({
    required List<ZyntraSellerProductCategory> categories,
    ZyntraSellerProductRecord? product,
  }) {
    return showModalBottomSheet<ZyntraSellerProductDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _ProductEditorSheet(
          categories: categories,
          product: product,
        );
      },
    );
  }

  Future<void> _createProduct(ZyntraSellerProductDraft draft) async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final notice = await ZyntraSellerProductsService.createProduct(profile: profile, draft: draft);
      await _reload();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice ?? 'Product added successfully.')),
      );
    } on ZyntraSellerProductsException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to add the product right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _updateProduct(
    ZyntraSellerProductRecord product,
    ZyntraSellerProductDraft draft,
  ) async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }

    setState(() {
      _busyProductIds.add(product.productId);
    });

    try {
      final notice = await ZyntraSellerProductsService.updateProduct(
        profile: profile,
        productId: product.productId,
        draft: draft,
      );
      await _reload();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice ?? 'Product updated successfully.')),
      );
    } on ZyntraSellerProductsException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update this product right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyProductIds.remove(product.productId);
        });
      }
    }
  }

  Future<void> _showProductActions(
    ZyntraSellerProductData data,
    ZyntraSellerProductRecord product,
  ) async {
    if (_isSubmitting || _busyProductIds.contains(product.productId)) {
      return;
    }

    final action = await showModalBottomSheet<_ProductAction>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.productName,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  product.categoryName,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
                ),
                const SizedBox(height: 16),
                _ActionTile(
                  icon: Icons.edit_rounded,
                  color: const Color(0xFF2563EB),
                  title: 'Edit listing',
                  subtitle: 'Update pricing, stock, category, description, and variants.',
                  onTap: () => Navigator.of(context).pop(_ProductAction.edit),
                ),
                const SizedBox(height: 12),
                _ActionTile(
                  icon: product.isArchived ? Icons.restore_rounded : Icons.archive_rounded,
                  color: product.isArchived ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                  title: product.isArchived ? 'Restore to catalog' : 'Archive from catalog',
                  subtitle: product.isArchived
                      ? 'Make this listing visible to shoppers again.'
                      : 'Hide this listing from active catalog views while keeping the record.',
                  onTap: () => Navigator.of(context).pop(_ProductAction.toggleArchive),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted) {
      return;
    }

    if (action == _ProductAction.edit) {
      await _openEditSheet(data, product);
      return;
    }

    final shouldProceed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(product.isArchived ? 'Restore product?' : 'Archive product?'),
          content: Text(
            product.isArchived
                ? 'This will return the listing to your active seller catalog.'
                : 'This matches the web product flow and removes the listing from your active catalog without deleting the record.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: product.isArchived ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
              ),
              child: Text(product.isArchived ? 'Restore' : 'Archive'),
            ),
          ],
        );
      },
    );

    if (shouldProceed != true) {
      return;
    }

    await _toggleArchive(product);
  }

  Future<void> _toggleArchive(ZyntraSellerProductRecord product) async {
    final profile = ZyntraSessionScope.read(context).profile;
    if (profile == null || profile.role != ZyntraUserRole.seller) {
      return;
    }

    setState(() {
      _busyProductIds.add(product.productId);
    });

    try {
      await ZyntraSellerProductsService.setProductArchived(
        profile: profile,
        productId: product.productId,
        archived: !product.isArchived,
      );
      await _reload();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(product.isArchived ? 'Product restored successfully.' : 'Product archived successfully.'),
        ),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to update this product right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyProductIds.remove(product.productId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final profile = session.profile;
    if (profile == null) {
      return const ColoredBox(
        color: Color(0xFFF6F8FC),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (profile.role != ZyntraUserRole.seller) {
      return const SizedBox.shrink();
    }

    return ColoredBox(
      color: const Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: FutureBuilder<ZyntraSellerProductData>(
          future: _productsFuture,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            final filteredProducts = data.products.where((product) {
              final query = _searchQuery.trim().toLowerCase();
              final matchesSearch = query.isEmpty || _productSearchText(product).contains(query);
              final matchesFilter = switch (_selectedFilter) {
                _SellerProductFilter.all => true,
                _SellerProductFilter.active => product.isActive,
                _SellerProductFilter.archived => product.isArchived,
                _SellerProductFilter.lowStock => product.isLowStock,
              };
              return matchesSearch && matchesFilter;
            }).toList();

            return RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: _SellerProductsBody(
                        data: data,
                        filteredProducts: filteredProducts,
                        searchController: _searchController,
                        searchQuery: _searchQuery,
                        selectedFilter: _selectedFilter,
                        busyProductIds: _busyProductIds,
                        isSubmitting: _isSubmitting,
                        onSearchChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                        onFilterChanged: (value) {
                          setState(() {
                            _selectedFilter = value;
                          });
                        },
                        onAddProduct: () => _openCreateSheet(data),
                        onManageProduct: (product) => _showProductActions(data, product),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SellerProductsBody extends StatelessWidget {
  const _SellerProductsBody({
    required this.data,
    required this.filteredProducts,
    required this.searchController,
    required this.searchQuery,
    required this.selectedFilter,
    required this.busyProductIds,
    required this.isSubmitting,
    required this.onSearchChanged,
    required this.onFilterChanged,
    required this.onAddProduct,
    required this.onManageProduct,
  });

  final ZyntraSellerProductData data;
  final List<ZyntraSellerProductRecord> filteredProducts;
  final TextEditingController searchController;
  final String searchQuery;
  final _SellerProductFilter selectedFilter;
  final Set<int> busyProductIds;
  final bool isSubmitting;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<_SellerProductFilter> onFilterChanged;
  final VoidCallback onAddProduct;
  final ValueChanged<ZyntraSellerProductRecord> onManageProduct;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ProductsHero(data: data, onAddProduct: onAddProduct, isSubmitting: isSubmitting),
        if (data.notice != null) ...[
          const SizedBox(height: 16),
          _NoticeCard(message: data.notice!),
        ],
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Catalog pulse',
          subtitle: 'Track listing volume, active visibility, archived inventory, and stock health at a glance.',
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              _SummaryCard(
                label: 'Total Products',
                value: '${data.totalProducts}',
                helper: 'All listings across your seller catalog',
                icon: Icons.grid_view_rounded,
                color: const Color(0xFF2563EB),
              ),
              const SizedBox(width: 14),
              _SummaryCard(
                label: 'Active',
                value: '${data.activeProducts}',
                helper: 'Visible to shoppers right now',
                icon: Icons.bolt_rounded,
                color: const Color(0xFF16A34A),
              ),
              const SizedBox(width: 14),
              _SummaryCard(
                label: 'Archived',
                value: '${data.archivedProducts}',
                helper: 'Parked listings ready to restore',
                icon: Icons.archive_rounded,
                color: const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 14),
              _SummaryCard(
                label: 'Low stock (<5)',
                value: '${data.lowStockProducts}',
                helper: 'Perfect time to replenish inventory',
                icon: Icons.error_outline_rounded,
                color: const Color(0xFFDC2626),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _SellerToolsCard(
          categoriesAvailable: data.categories.isNotEmpty,
          onAddProduct: data.categories.isNotEmpty && !isSubmitting ? onAddProduct : null,
          isSubmitting: isSubmitting,
        ),
        const SizedBox(height: 22),
        _SectionHeader(
          title: 'Product catalog',
          subtitle: 'Search, filter, review, and jump into quick actions exactly where your listings need attention.',
        ),
        const SizedBox(height: 12),
        _SearchField(controller: searchController, onChanged: onSearchChanged),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: _SellerProductFilter.values
              .map(
                (filter) => _FilterChipButton(
                  label: filter.label,
                  selected: selectedFilter == filter,
                  onTap: () => onFilterChanged(filter),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 18),
        if (filteredProducts.isEmpty)
          _EmptyProductsState(
            query: searchQuery,
            canAdd: data.categories.isNotEmpty,
            onAddProduct: onAddProduct,
          )
        else
          ...filteredProducts.map(
            (product) => Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _ProductCard(
                product: product,
                isBusy: busyProductIds.contains(product.productId),
                onManage: () => onManageProduct(product),
              ),
            ),
          ),
      ],
    );
  }
}

class _ProductsHero extends StatelessWidget {
  const _ProductsHero({
    required this.data,
    required this.onAddProduct,
    required this.isSubmitting,
  });

  final ZyntraSellerProductData data;
  final VoidCallback onAddProduct;
  final bool isSubmitting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seller = data.profile.sellerProfile;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF0F766E), Color(0xFF2563EB)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(32),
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
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(22),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.inventory_2_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Product cockpit',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.74),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      seller?.storeName ?? 'Seller products',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Keep every SKU tuned, polished, and launch-ready with mobile-first catalog management.',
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
              _HeroChip(icon: Icons.visibility_rounded, label: '${data.activeProducts} active listings'),
              _HeroChip(icon: Icons.grid_view_rounded, label: '${data.totalProducts} total products'),
              _HeroChip(icon: Icons.warehouse_rounded, label: '${data.totalUnits} units tracked'),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: isSubmitting || data.categories.isEmpty ? null : onAddProduct,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF0F172A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            ),
            icon: isSubmitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0F172A)),
                  )
                : const Icon(Icons.add_circle_outline_rounded),
            label: Text(isSubmitting ? 'Saving...' : 'Add Product'),
          ),
        ],
      ),
    );
  }
}

class _SellerToolsCard extends StatelessWidget {
  const _SellerToolsCard({
    required this.categoriesAvailable,
    required this.onAddProduct,
    required this.isSubmitting,
  });

  final bool categoriesAvailable;
  final VoidCallback? onAddProduct;
  final bool isSubmitting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.tune_rounded, color: Color(0xFF2563EB)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Seller tools', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                      categoriesAvailable
                          ? 'Add fresh listings with rich descriptions, pricing, variants, and product images.'
                          : 'Category data is unavailable right now, so product creation is temporarily disabled.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onAddProduct,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
            icon: isSubmitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.add_rounded),
            label: Text(isSubmitting ? 'Saving...' : 'Create listing'),
          ),
        ],
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.isBusy,
    required this.onManage,
  });

  final ZyntraSellerProductRecord product;
  final bool isBusy;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = product.isArchived ? const Color(0xFFF59E0B) : const Color(0xFF16A34A);
    final lowStockColor = product.isLowStock ? const Color(0xFFDC2626) : const Color(0xFF16A34A);
    final descriptionPreview = _plainText(product.description);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 720;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ProductHeader(product: product),
                    const SizedBox(height: 16),
                    _ProductMetrics(product: product),
                  ],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _ProductHeader(product: product)),
                    const SizedBox(width: 16),
                    SizedBox(width: 260, child: _ProductMetrics(product: product)),
                  ],
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetaPill(
                    label: product.isArchived ? 'Archived' : 'Active',
                    color: statusColor,
                  ),
                  _MetaPill(
                    label: product.isLowStock ? 'Low stock' : 'Stock healthy',
                    color: lowStockColor,
                  ),
                  if (product.variantType != 'none')
                    _MetaPill(
                      label: '${_variantTypeLabel(product.variantType)} · ${product.variantOptions.length}',
                      color: const Color(0xFF4338CA),
                    ),
                  _MetaPill(
                    label: product.categoryName,
                    color: const Color(0xFF2563EB),
                  ),
                ],
              ),
              if (descriptionPreview.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  descriptionPreview,
                  maxLines: compact ? 4 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFF475569),
                    height: 1.5,
                  ),
                ),
              ],
              if (product.variantOptions.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: product.variantOptions
                      .map(
                        (option) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            option,
                            style: const TextStyle(color: Color(0xFF334155), fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Updated ${_relative(product.updatedAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: isBusy ? null : onManage,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    ),
                    icon: isBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.more_horiz_rounded),
                    label: Text(isBusy ? 'Working...' : 'Actions'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ProductHeader extends StatelessWidget {
  const _ProductHeader({required this.product});

  final ZyntraSellerProductRecord product;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ProductThumbnail(imageUrl: product.coverImageUrl),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.productName,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, height: 1.15),
              ),
              const SizedBox(height: 6),
              Text(
                product.categoryName,
                style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B)),
              ),
              const SizedBox(height: 10),
              Text(
                _money(product.price),
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProductMetrics extends StatelessWidget {
  const _ProductMetrics({required this.product});

  final ZyntraSellerProductRecord product;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Wrap(
        spacing: 18,
        runSpacing: 12,
        children: [
          _MiniMetric(label: 'Qty', value: '${product.quantity}'),
          _MiniMetric(label: 'Created', value: _dateLabel(product.createdAt)),
          _MiniMetric(label: 'Images', value: '${product.imageUrls.length}'),
        ],
      ),
    );
  }
}

class _ProductThumbnail extends StatelessWidget {
  const _ProductThumbnail({required this.imageUrl});

  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Image.network(
          imageUrl!,
          width: 92,
          height: 92,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => _thumbnailFallback(),
        ),
      );
    }
    return _thumbnailFallback();
  }

  Widget _thumbnailFallback() {
    return Container(
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE0E7FF), Color(0xFFDBEAFE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: const Icon(Icons.photo_library_rounded, color: Color(0xFF4338CA), size: 34),
    );
  }
}

class _ProductEditorSheet extends StatefulWidget {
  const _ProductEditorSheet({
    required this.categories,
    this.product,
  });

  final List<ZyntraSellerProductCategory> categories;
  final ZyntraSellerProductRecord? product;

  @override
  State<_ProductEditorSheet> createState() => _ProductEditorSheetState();
}

class _ProductEditorSheetState extends State<_ProductEditorSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _priceController;
  late final TextEditingController _quantityController;
  late final TextEditingController _variantValuesController;
  late int? _selectedCategoryId;
  late String _variantType;
  List<ZyntraSellerProductImageSelection> _selectedImages = const <ZyntraSellerProductImageSelection>[];
  bool _pickingImages = false;

  bool get _isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _nameController = TextEditingController(text: product?.productName ?? '');
    _descriptionController = TextEditingController(text: product?.description ?? '');
    _priceController = TextEditingController(text: product == null ? '' : product.price.toStringAsFixed(2));
    _quantityController = TextEditingController(text: product == null ? '' : '${product.quantity}');
    _variantValuesController = TextEditingController(text: product?.variantValues ?? '');
    _selectedCategoryId = product?.categoryId ?? (widget.categories.isNotEmpty ? widget.categories.first.id : null);
    _variantType = product?.variantType ?? 'none';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _priceController.dispose();
    _quantityController.dispose();
    _variantValuesController.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    setState(() {
      _pickingImages = true;
    });

    try {
      final picked = await ZyntraSellerProductsService.pickImages();
      if (!mounted || picked.isEmpty) {
        return;
      }
      setState(() {
        final names = _selectedImages.map((image) => image.fileName).toSet();
        final additions = picked.where((image) => !names.contains(image.fileName)).toList();
        _selectedImages = [..._selectedImages, ...additions];
      });
    } on ZyntraSellerProductsException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to pick images right now.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _pickingImages = false;
        });
      }
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    if (_selectedCategoryId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please choose a category.')),
      );
      return;
    }
    final variantValues = _variantType == 'none' ? '' : _variantValuesController.text.trim();
    if (_variantType != 'none' && variantValues.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please provide at least one variant option.')),
      );
      return;
    }

    Navigator.of(context).pop(
      ZyntraSellerProductDraft(
        productName: _nameController.text.trim(),
        categoryId: _selectedCategoryId!,
        description: _descriptionController.text.trim(),
        price: double.parse(_priceController.text.trim()),
        quantity: int.parse(_quantityController.text.trim()),
        variantType: _variantType,
        variantValues: variantValues,
        images: _selectedImages,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEditing ? 'Update product' : 'Add product',
                            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _isEditing
                                ? 'Refine the listing with fresh pricing, stock, variants, or new images.'
                                : 'Upload rich descriptions, media, and pricing from one streamlined mobile form.',
                            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    children: [
                      _EditorFieldCard(
                        title: 'Core listing',
                        subtitle: 'Set the title and category shoppers will see first.',
                        child: Column(
                          children: [
                            TextFormField(
                              controller: _nameController,
                              textCapitalization: TextCapitalization.words,
                              decoration: _inputDecoration('Product name'),
                              validator: (value) {
                                if ((value ?? '').trim().isEmpty) {
                                  return 'Enter a product name';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<int>(
                              initialValue: _selectedCategoryId,
                              items: widget.categories
                                  .map(
                                    (category) => DropdownMenuItem<int>(
                                      value: category.id,
                                      child: Text(category.name),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) {
                                setState(() {
                                  _selectedCategoryId = value;
                                });
                              },
                              decoration: _inputDecoration('Category'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _EditorFieldCard(
                        title: 'Description',
                        subtitle: 'Give buyers the specs, highlights, and reasons to buy.',
                        child: TextFormField(
                          controller: _descriptionController,
                          minLines: 5,
                          maxLines: 8,
                          decoration: _inputDecoration('Describe this product'),
                          validator: (value) {
                            if ((value ?? '').trim().isEmpty) {
                              return 'Enter a description';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      _EditorFieldCard(
                        title: 'Pricing and stock',
                        subtitle: 'Control how the listing is priced and how many units are available.',
                        child: Column(
                          children: [
                            TextFormField(
                              controller: _priceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: _inputDecoration('Price').copyWith(prefixText: '₱ '),
                              validator: (value) {
                                final parsed = double.tryParse((value ?? '').trim());
                                if (parsed == null || parsed < 0) {
                                  return 'Enter a valid price';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _quantityController,
                              keyboardType: TextInputType.number,
                              decoration: _inputDecoration('Quantity'),
                              validator: (value) {
                                final parsed = int.tryParse((value ?? '').trim());
                                if (parsed == null || parsed < 0) {
                                  return 'Enter a valid quantity';
                                }
                                return null;
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _EditorFieldCard(
                        title: 'Variants',
                        subtitle: 'Match the web flow with optional size or color groups.',
                        child: Column(
                          children: [
                            DropdownButtonFormField<String>(
                              initialValue: _variantType,
                              items: const [
                                DropdownMenuItem(value: 'none', child: Text('No variants')),
                                DropdownMenuItem(value: 'sizes', child: Text('Sizes')),
                                DropdownMenuItem(value: 'colors', child: Text('Colors')),
                              ],
                              onChanged: (value) {
                                if (value == null) {
                                  return;
                                }
                                setState(() {
                                  _variantType = value;
                                  if (_variantType == 'none') {
                                    _variantValuesController.clear();
                                  }
                                });
                              },
                              decoration: _inputDecoration('Variant type'),
                            ),
                            if (_variantType != 'none') ...[
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _variantValuesController,
                                decoration: _inputDecoration(
                                  _variantType == 'sizes'
                                      ? 'e.g. Small, Medium, Large'
                                      : 'e.g. Black, Navy, Forest',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _EditorFieldCard(
                        title: _isEditing ? 'Add more images' : 'Product images',
                        subtitle: _isEditing
                            ? 'The web editor updates details only, but mobile can also attach new images here.'
                            : 'You can attach multiple product images for the listing.',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (widget.product != null && widget.product!.imageUrls.isNotEmpty) ...[
                              Text(
                                'Current media',
                                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 78,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemBuilder: (context, index) => ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: Image.network(
                                      widget.product!.imageUrls[index],
                                      width: 78,
                                      height: 78,
                                      fit: BoxFit.cover,
                                      errorBuilder: (context, error, stackTrace) => Container(
                                        width: 78,
                                        height: 78,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE2E8F0),
                                          borderRadius: BorderRadius.circular(18),
                                        ),
                                        child: const Icon(Icons.broken_image_outlined),
                                      ),
                                    ),
                                  ),
                                  separatorBuilder: (context, index) => const SizedBox(width: 10),
                                  itemCount: widget.product!.imageUrls.length,
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                            FilledButton.tonalIcon(
                              onPressed: _pickingImages ? null : _pickImages,
                              icon: _pickingImages
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.add_photo_alternate_outlined),
                              label: Text(_pickingImages ? 'Picking...' : 'Choose images'),
                            ),
                            if (_selectedImages.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _selectedImages
                                    .map(
                                      (image) => InputChip(
                                        label: Text(image.fileName, overflow: TextOverflow.ellipsis),
                                        onDeleted: () {
                                          setState(() {
                                            _selectedImages = _selectedImages.where((item) => item.fileName != image.fileName).toList();
                                          });
                                        },
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _submit,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: Text(_isEditing ? 'Save changes' : 'Add product'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hintText) {
    return InputDecoration(
      hintText: hintText,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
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
}

class _EditorFieldCard extends StatelessWidget {
  const _EditorFieldCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Ink(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: 'Search product name, category, or variant',
        prefixIcon: const Icon(Icons.search_rounded),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.2),
        ),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : const Color(0xFF334155),
            fontWeight: FontWeight.w700,
          ),
        ),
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
        Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45)),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.value,
    required this.helper,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final String helper;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 240,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(color: Color(0x120F172A), blurRadius: 18, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: const Color(0xFF64748B),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(helper, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFF64748B), height: 1.4)),
        ],
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFDBEAFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: const Color(0xFF334155), height: 1.45))),
        ],
      ),
    );
  }
}

class _EmptyProductsState extends StatelessWidget {
  const _EmptyProductsState({
    required this.query,
    required this.canAdd,
    required this.onAddProduct,
  });

  final String query;
  final bool canAdd;
  final VoidCallback onAddProduct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xFFE0E7FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF4338CA), size: 28),
          ),
          const SizedBox(height: 14),
          Text('No products found', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            query.trim().isEmpty
                ? 'Start your seller catalog by adding a product with pricing, stock, and optional images.'
                : 'Try another search term or switch filters to see more listings.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFF64748B), height: 1.45),
          ),
          if (query.trim().isEmpty && canAdd) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAddProduct,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add your first product'),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF64748B), fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(value, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
      ],
    );
  }
}

enum _SellerProductFilter {
  all('All listings'),
  active('Active'),
  archived('Archived'),
  lowStock('Low stock');

  const _SellerProductFilter(this.label);

  final String label;
}

enum _ProductAction { edit, toggleArchive }

String _productSearchText(ZyntraSellerProductRecord product) {
  return [
    product.productName,
    product.categoryName,
    product.variantType,
    product.variantValues,
    _plainText(product.description),
  ].join(' ').toLowerCase();
}

String _plainText(String htmlLike) {
  final cleaned = htmlLike
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned;
}

String _variantTypeLabel(String value) {
  switch (value) {
    case 'sizes':
      return 'Sizes';
    case 'colors':
      return 'Colors';
    default:
      return 'Variants';
  }
}

String _money(double value) {
  final fixed = value.toStringAsFixed(2);
  final parts = fixed.split('.');
  final chars = parts.first.split('').reversed.toList();
  final buffer = StringBuffer();
  for (var index = 0; index < chars.length; index += 1) {
    if (index > 0 && index % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(chars[index]);
  }
  return '₱${buffer.toString().split('').reversed.join()}.${parts[1]}';
}

String _dateLabel(DateTime? value) {
  if (value == null) {
    return '—';
  }
  return '${_month(value.month)} ${value.day.toString().padLeft(2, '0')}';
}

String _dateTimeLabel(DateTime? value) {
  if (value == null) {
    return '—';
  }
  return '${_month(value.month)} ${value.day.toString().padLeft(2, '0')}, ${value.year} ${_hourMinute(value)}';
}

String _relative(DateTime? value) {
  if (value == null) {
    return 'just now';
  }
  final diff = DateTime.now().difference(value);
  if (diff.inMinutes < 1) {
    return 'just now';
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
  return _dateTimeLabel(value);
}

String _hourMinute(DateTime value) {
  final hour = value.hour > 12 ? value.hour - 12 : (value.hour == 0 ? 12 : value.hour);
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:${value.minute.toString().padLeft(2, '0')} $suffix';
}

String _month(int month) {
  return const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];
}
