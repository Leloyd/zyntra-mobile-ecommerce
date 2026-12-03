import 'package:flutter/material.dart';
import 'package:zyntra/supabase_config.dart';
import 'package:zyntra/zyntra_login_page.dart';
import 'package:zyntra/zyntra_signup_page.dart';
import 'package:zyntra/zyntra_profile_page.dart';
import 'package:zyntra/zyntra_session.dart';

class ZyntraAccountPage extends StatelessWidget {
  const ZyntraAccountPage({super.key, this.preferSignup = false});

  final bool preferSignup;

  @override
  Widget build(BuildContext context) {
    if (!ZyntraSupabaseConfig.isConfigured) {
      return preferSignup ? const ZyntraSignupPage(showBottomNavigation: false) : const ZyntraLoginPage();
    }

    final session = ZyntraSessionScope.watch(context);

    if (session.isLoading && !session.isAuthenticated) {
      return const _ZyntraSessionLoadingView();
    }

    if (session.isRestricted) {
      return ZyntraLoginPage(noticeMessage: session.message);
    }

    if (!session.isAuthenticated) {
      return preferSignup
          ? const ZyntraSignupPage(showBottomNavigation: false)
          : ZyntraLoginPage(noticeMessage: session.message);
    }

    return const ZyntraProfilePage();
  }
}

class _ZyntraSessionLoadingView extends StatelessWidget {
  const _ZyntraSessionLoadingView();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFF6F8FC),
      child: SafeArea(
        bottom: false,
        child: Center(
          child: CircularProgressIndicator(),
        ),
      ),
    );
  }
}
