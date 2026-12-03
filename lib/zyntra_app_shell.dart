import 'package:flutter/material.dart';
import 'package:zyntra/widgets/zyntra_bottom_nav.dart';
import 'package:zyntra/zyntra_account_page.dart';
import 'package:zyntra/zyntra_buyer_hub_page.dart';
import 'package:zyntra/zyntra_buyer_orders_page.dart';
import 'package:zyntra/zyntra_home_page.dart';
import 'package:zyntra/zyntra_rider_dashboard_page.dart';
import 'package:zyntra/zyntra_rider_earnings_page.dart';
import 'package:zyntra/zyntra_rider_overview_page.dart';
import 'package:zyntra/zyntra_seller_dashboard_page.dart';
import 'package:zyntra/zyntra_seller_orders_page.dart';
import 'package:zyntra/zyntra_seller_products_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraAppShell extends StatefulWidget {
  const ZyntraAppShell({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<ZyntraAppShell> createState() => _ZyntraAppShellState();
}

class _ZyntraAppShellState extends State<ZyntraAppShell> {
  late final PageController _pageController;
  late int _selectedIndex;
  bool _preferSignupInAccountTab = false;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex;
    _pageController = PageController(initialPage: _selectedIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _handleDestinationSelected(int index) {
    if (index == 3) {
      _openAccountTab();
      return;
    }

    if (_selectedIndex == index) {
      return;
    }

    setState(() {
      _selectedIndex = index;
      _preferSignupInAccountTab = false;
    });

    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeInOutCubic,
    );
  }

  void _handlePageChanged(int index) {
    if (_selectedIndex == index) {
      return;
    }

    setState(() {
      _selectedIndex = index;
      if (index != 3) {
        _preferSignupInAccountTab = false;
      }
    });
  }

  void _openAccountTab({bool preferSignup = false}) {
    if (_selectedIndex == 3 && _preferSignupInAccountTab == preferSignup) {
      return;
    }

    setState(() {
      _selectedIndex = 3;
      _preferSignupInAccountTab = preferSignup;
    });

    _pageController.animateToPage(
      3,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ZyntraSessionScope.watch(context);
    final pages = _buildPagesForSession(session);

    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: _handlePageChanged,
        physics: const NeverScrollableScrollPhysics(),
        children: pages,
      ),
      bottomNavigationBar: ZyntraBottomNav(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _handleDestinationSelected,
      ),
    );
  }

  List<Widget> _buildPagesForSession(ZyntraSessionController session) {
    if (!session.isAuthenticated) {
      return [
        ZyntraHomePage(
          onOpenAccountTab: _openAccountTab,
          onOpenSignupTab: () => _openAccountTab(preferSignup: true),
        ),
        const ZyntraAccountPage(),
        const ZyntraAccountPage(),
        ZyntraAccountPage(preferSignup: _preferSignupInAccountTab),
      ];
    }

    return switch (session.profile?.role) {
      ZyntraUserRole.seller => const [
          ZyntraSellerDashboardPage(),
          ZyntraSellerOrdersPage(),
          ZyntraSellerProductsPage(),
          ZyntraAccountPage(),
        ],
      ZyntraUserRole.rider => [
          const ZyntraRiderOverviewPage(),
          const ZyntraRiderDashboardPage(
            title: 'My Assignments',
            subtitle: 'Track your claimed pickups, delivery progress, and completed drop-offs.',
            prioritizeMine: true,
          ),
          const ZyntraRiderEarningsPage(),
          const ZyntraAccountPage(),
        ],
      _ => [
          ZyntraHomePage(
            onOpenAccountTab: _openAccountTab,
            onOpenSignupTab: () => _openAccountTab(preferSignup: true),
          ),
          ZyntraBuyerHubPage(
            onOpenTrackOrdersTab: () => _handleDestinationSelected(2),
          ),
          const ZyntraBuyerOrdersPage(),
          const ZyntraAccountPage(),
        ],
    };
  }
}
