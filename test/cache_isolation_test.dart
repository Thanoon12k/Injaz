import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:injaz/models.dart';
import 'package:injaz/store.dart';

void main() {
  late Directory dir;
  late AppStore store;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('injaz-cache-test');
    store = AppStore.forTesting();
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  test('guest, Alice and Bob remain isolated; switching preserves prior data', () async {
    await store.load(documentsDirectory: dir);
    store.addTask(Task(title: 'Guest task'));
    store.activateScopeForTest('alice');
    expect(store.tasks, isEmpty);
    store.addTask(Task(title: 'Alice task'));
    store.addIdea(Idea(title: 'Alice idea', images: ['img_one.jpg']));
    store.setProfile('Alice', 'Private Bio');
    store.mediaFile('img_one.jpg').writeAsStringSync('Alice photo');
    final aliceGeneration = store.scopeGeneration;
    store.activateScopeForTest('bob');
    expect(store.scopeGeneration, isNot(aliceGeneration));
    expect(store.tasks, isEmpty);
    expect(store.ideas, isEmpty);
    expect(store.name, isEmpty);
    expect(store.mediaFile('img_one.jpg').existsSync(), isFalse);
    store.addTask(Task(title: 'Bob task'));
    store.activateScopeForTest('alice');
    expect(store.tasks.single.title, 'Alice task');
    expect(store.ideas.single.title, 'Alice idea');
    expect(store.name, 'Alice');
    expect(store.mediaFile('img_one.jpg').readAsStringSync(), 'Alice photo');
    store.activateScopeForTest(null);
    expect(store.tasks.single.title, 'Guest task');
    // A fresh store cannot see a previously signed-in account's cache.
    final reopened = AppStore.forTesting();
    await reopened.load(documentsDirectory: dir);
    expect(reopened.tasks.single.title, 'Guest task');
    reopened.activateScopeForTest('bob');
    expect(reopened.tasks.single.title, 'Bob task');
    reopened.dispose();
  });

  test('legacy account cache is quarantined without deleting or exposing it', () async {
    File('${dir.path}/injaz_data.json').writeAsStringSync(jsonEncode({
      'owner': 'alice',
      'tasks': [Task(title: 'Old owner task').toJson()],
      'ideas': [Idea(title: 'Old owner idea', images: ['old.jpg']).toJson()],
    }));
    final oldMedia = Directory('${dir.path}/media')..createSync();
    File('${oldMedia.path}/old.jpg').writeAsStringSync('synthetic photo');
    await store.load(documentsDirectory: dir);
    expect(store.tasks, isEmpty);
    expect(store.mediaFile('old.jpg').existsSync(), isFalse);
    store.activateScopeForTest('bob');
    expect(store.tasks, isEmpty);
    store.activateScopeForTest('alice');
    expect(store.tasks, isEmpty);
    expect(store.mediaFile('old.jpg').existsSync(), isFalse);
    expect(File('${dir.path}/injaz_data.json').existsSync(), isTrue);
    expect(File('${oldMedia.path}/old.jpg').readAsStringSync(), 'synthetic photo');
  });

  test('legacy guest cache migrates without exposing other profiles', () async {
    File('${dir.path}/injaz_data.json').writeAsStringSync(jsonEncode({
      'owner': null,
      'offline_chosen': true,
      'tasks': [Task(title: 'Legacy guest task').toJson()],
    }));
    await store.load(documentsDirectory: dir);
    expect(store.tasks.single.title, 'Legacy guest task');
    store.activateScopeForTest('alice');
    expect(store.tasks, isEmpty);
  });

  test('guest erase removes tasks, profile, media and idea cache but not other accounts', () async {
    await store.load(documentsDirectory: dir);
    store.addTask(Task(title: 'Synthetic task'));
    store.addIdea(Idea(title: 'Synthetic idea', voice: 'voice.m4a'));
    store.mediaFile('voice.m4a').writeAsStringSync('synthetic recording');
    store.setProfile('Guest', 'Synthetic');
    store.activateScopeForTest('alice');
    store.addTask(Task(title: 'Separate user task'));
    store.activateScopeForTest(null);
    store.eraseGuestData();
    expect(store.tasks, isEmpty);
    expect(store.ideas, isEmpty);
    expect(store.name, isEmpty);
    expect(store.mediaFile('voice.m4a').existsSync(), isFalse);
    store.activateScopeForTest('alice');
    expect(store.tasks.single.title, 'Separate user task');
  });

  test('media names cannot escape the current account folder', () async {
    await store.load(documentsDirectory: dir);
    expect(() => store.mediaFile('../account_alice/media/x.jpg'), throwsArgumentError);
    expect(() => store.mediaFile('..'), throwsArgumentError);
  });
}
