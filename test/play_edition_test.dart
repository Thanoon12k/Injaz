import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:injaz/config.dart';
import 'package:injaz/main.dart';
import 'package:injaz/screens/settings.dart';
import 'package:injaz/store.dart';

void main() {
  testWidgets('public build starts with the actual offline task/idea UI, no cloud login', (tester) async {
    final dir = Directory.systemTemp.createTempSync('injaz-play-test');
    await AppStore.I.load(documentsDirectory: dir);
    await tester.pumpWidget(const InjazApp());
    await tester.pumpAndSettle();
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('Continue with Google'), findsNothing);
    expect(AppStore.I.signedIn, isFalse);
    expect(AppStore.I.supabaseReady, isFalse);
    // Render the same settings page public users access from the home avatar.
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Google to sync'), findsNothing);
    await tester.scrollUntilVisible(find.text('Delete local data'), 250);
    expect(find.text('Delete local data'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    dir.deleteSync(recursive: true);
  }, skip: cloudSyncEnabled);
}
