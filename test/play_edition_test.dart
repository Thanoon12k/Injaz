import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:injaz/config.dart';
import 'package:injaz/main.dart';
import 'package:injaz/store.dart';
import 'package:injaz/screens/settings.dart';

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
    // Navigate the same route a public user uses.
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Google to sync'), findsNothing);
    final settingsList = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(ListView));
    final settingsScrollable = find.descendant(of: settingsList, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Delete local data'), 250, scrollable: settingsScrollable);
    expect(find.text('Delete local data'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    dir.deleteSync(recursive: true);
  }, skip: cloudSyncEnabled);
}
