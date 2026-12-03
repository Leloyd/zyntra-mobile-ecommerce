import 'dart:async';

import 'package:flutter/material.dart';
import 'package:app_links/app_links.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zyntra/supabase_config.dart';
import 'package:zyntra/zyntra_app_shell.dart';
import 'package:zyntra/zyntra_password_reset_page.dart';
import 'package:zyntra/zyntra_session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ZyntraSupabaseConfig.initialize();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final ZyntraSessionController _sessionController;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final AppLinks _appLinks;
  StreamSubscription<AuthState>? _authStateSubscription;
  StreamSubscription<Uri>? _appLinkSubscription;
  bool _recoveryRouteVisible = false;

  @override
  void initState() {
    super.initState();
    _sessionController = ZyntraSessionController();
    _sessionController.initialize();
    _appLinks = AppLinks();
    _authStateSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.passwordRecovery) {
        _openRecoveryPage();
      }
    });
    _appLinkSubscription = _appLinks.uriLinkStream.listen((uri) {
      unawaited(_handleIncomingAuthLink(uri));
    });
  }

  @override
  void dispose() {
    _authStateSubscription?.cancel();
    _appLinkSubscription?.cancel();
    _sessionController.dispose();
    super.dispose();
  }

  bool _isRecoveryUri(Uri uri) {
    final normalized = uri.toString();
    if (!normalized.startsWith('${ZyntraSupabaseConfig.authCallbackScheme}://')) {
      return false;
    }
    final decoded = normalized.replaceAll('#', normalized.contains('?') ? '&' : '?');
    final parsed = Uri.tryParse(decoded);
    if (parsed == null) {
      return false;
    }
    final type = (parsed.queryParameters['type'] ?? '').trim().toLowerCase();
    final mode = (parsed.queryParameters['mode'] ?? '').trim().toLowerCase();
    return uri.host == ZyntraSupabaseConfig.authCallbackHost &&
        (type == 'recovery' || mode == 'recovery' || uri.path.contains('recovery'));
  }

  Future<void> _handleIncomingAuthLink(Uri uri) async {
    if (!ZyntraSupabaseConfig.isConfigured || !_isRecoveryUri(uri)) {
      return;
    }

    try {
      await Supabase.instance.client.auth.getSessionFromUrl(uri);
      _openRecoveryPage();
    } on AuthException catch (error) {
      _openRecoveryPage(initialMessage: error.message, initialError: true);
    } catch (_) {
      _openRecoveryPage(
        initialMessage: 'Unable to verify your recovery link. Please request a new reset email.',
        initialError: true,
      );
    }
  }

  void _openRecoveryPage({String? initialMessage, bool initialError = false}) {
    if (_recoveryRouteVisible) {
      return;
    }
    final navigator = _navigatorKey.currentState;
    if (navigator == null) {
      return;
    }
    _recoveryRouteVisible = true;
    navigator
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ZyntraPasswordRecoveryPage(
              initialMessage: initialMessage,
              initialError: initialError,
            ),
          ),
        )
        .whenComplete(() {
          _recoveryRouteVisible = false;
        });
  }

  @override
  Widget build(BuildContext context) {
    return ZyntraSessionScope(
      controller: _sessionController,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'Zyntra',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
          useMaterial3: true,
        ),
        home: const ZyntraAppShell(),
      ),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  int _counter = 0;

  void _incrementCounter() {
    setState(() {
      // This call to setState tells the Flutter framework that something has
      // changed in this State, which causes it to rerun the build method below
      // so that the display can reflect the updated values. If we changed
      // _counter without calling setState(), then the build method would not be
      // called again, and so nothing would appear to happen.
      _counter++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    return Scaffold(
      appBar: AppBar(
        // TRY THIS: Try changing the color here to a specific color (to
        // Colors.amber, perhaps?) and trigger a hot reload to see the AppBar
        // change color while the other colors stay the same.
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        // Here we take the value from the MyHomePage object that was created by
        // the App.build method, and use it to set our appbar title.
        title: Text(widget.title),
      ),
      body: Center(
        // Center is a layout widget. It takes a single child and positions it
        // in the middle of the parent.
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
          // Column is also a layout widget. It takes a list of children and
          // arranges them vertically. By default, it sizes itself to fit its
          // children horizontally, and tries to be as tall as its parent.
          //
          // Column has various properties to control how it sizes itself and
          // how it positions its children. Here we use mainAxisAlignment to
          // center the children vertically; the main axis here is the vertical
          // axis because Columns are vertical (the cross axis would be
          // horizontal).
          //
          // TRY THIS: Invoke "debug painting" (choose the "Toggle Debug Paint"
          // action in the IDE, or press "p" in the console), to see the
          // wireframe for each widget.
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Build your first Flutter experience with a clean starting point for your mobile app.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Ready to explore?',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _counter == 0
                        ? 'Tap the button below to get started.'
                        : 'You have started your journey $_counter time${_counter == 1 ? '' : 's'}.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _incrementCounter,
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text('Get Started'),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
