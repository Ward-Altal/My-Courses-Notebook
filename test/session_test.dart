import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_courses_notebook/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, Object> session(String id) => {
  'access_token': 'sample-$id',
  'token_type': 'bearer',
  'user': {'id': id, 'email': '$id@example.com'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'test-session';
  late SharedPreferences prefs;
  late Supabase app;
  // Supabase's JSON isolate needs a real event loop for setup and disposal.
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({key: jsonEncode(session('alice'))});
    prefs = await SharedPreferences.getInstance();
    app = await Supabase.initialize(
      url: 'https://notebook.invalid',
      publishableKey: 'sb_publishable_test',
      authOptions: FlutterAuthClientOptions(
        localStorage: SharedPreferencesLocalStorage(persistSessionKey: key),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        http.Response json(Object value) => http.Response(
          jsonEncode(value),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
        switch (request.url.path) {
          case '/auth/v1/logout':
            expect(request.url.queryParameters['scope'], 'local');
            return http.Response('', 204, request: request);
          case '/auth/v1/token':
            expect(jsonDecode(request.body)['email'], 'bob@example.com');
            return json(session('bob'));
          case '/rest/v1/courses':
            final token = request.headers['authorization'];
            expect(token, anyOf('Bearer sample-alice', 'Bearer sample-bob'));
            return json([
              {
                'id': 1,
                'name': token == 'Bearer sample-alice' ? 'Geometry' : 'English',
                'code': '101',
                'instructor': 'Teacher',
                'description': '',
                'color': 0,
              },
            ]);
          case '/rest/v1/entries':
            return json([]);
          default:
            fail('Unexpected request ${request.url.path}');
        }
      }),
    );
  });
  tearDownAll(() => app.dispose());

  testWidgets(
    'restore a saved session, log out inside a course and sign in as another user',
    (tester) async {
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      expect(app.client.auth.currentUser?.id, 'alice');
      await tester.tap(find.text('Geometry'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DrawerButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Profile and logout'));
      await tester.pumpAndSettle();
      expect(find.textContaining('alice@example.com'), findsOneWidget);
      await tester.tap(find.text('Log out'));
      // The SDK awaits its storage initialization in the setup zone.
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(app.client.auth.currentSession, isNull);
      expect(prefs.containsKey(key), isFalse);

      await tester.enterText(
        find.byKey(const ValueKey('email')),
        'bob@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('password')),
        'sample-password',
      );
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(app.client.auth.currentUser?.id, 'bob');
      expect(jsonDecode(prefs.getString(key)!)['user']['id'], 'bob');
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Geometry', skipOffstage: false), findsNothing);
      expect(Navigator.canPop(tester.element(find.text('English'))), isFalse);
    },
  );
}
