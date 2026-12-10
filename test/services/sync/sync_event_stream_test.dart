import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/sync/sync_event_stream.dart';

/// A change feed the test writes to by hand, one response per connect.
class _FakeFeed {
  final requests = <http.BaseRequest>[];
  final statuses = <int>[];
  final bodies = <StreamController<List<int>>>[];

  http.Client client() => MockClient.streaming((request, _) async {
    requests.add(request);
    final status = statuses.isEmpty ? 200 : statuses.removeAt(0);
    final body = StreamController<List<int>>();
    bodies.add(body);
    return http.StreamedResponse(body.stream, status);
  });

  void write(String text) => bodies.last.add(utf8.encode(text));
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('SseParser', () {
    List<SseEvent> parse(String body) {
      final parser = SseParser();
      return [
        for (final line in const LineSplitter().convert(body))
          ?parser.addLine(line),
      ];
    }

    test('dispatches sync events and skips heartbeats', () {
      final events = parse(
        'retry: 5000\n\n: ping\n\n'
        'event: sync\ndata: {"syncedAt": 42}\n\n',
      );
      expect(events, hasLength(2));
      expect(events[0].retry, const Duration(milliseconds: 5000));
      expect(events[0].event, '');
      expect(events[1].event, 'sync');
      expect(syncedAtOf(events[1]), 42);
    });

    test('joins multi-line data and defaults the event name', () {
      final events = parse('data:a\ndata: b\n\n');
      expect(events.single.event, 'message');
      expect(events.single.data, 'a\nb');
      expect(syncedAtOf(events.single), isNull);
    });

    test('ignores a malformed sync payload', () {
      final events = parse('event: sync\ndata: nope\n\n');
      expect(syncedAtOf(events.single), isNull);
    });
  });

  group('SyncPushScheduler', () {
    late int watermark;
    late bool syncing;
    late int lastSync;
    late int runs;
    late SyncPushScheduler scheduler;

    setUp(() {
      watermark = 100;
      syncing = false;
      lastSync = 0;
      runs = 0;
      scheduler = SyncPushScheduler(
        watermark: () => watermark,
        isSyncing: () => syncing,
        runSync: () async {
          runs++;
          watermark = 1000;
        },
        lastSyncAt: () => lastSync,
        debounce: const Duration(milliseconds: 5),
      );
    });

    tearDown(() => scheduler.cancel());

    test('drops the echo of its own change', () async {
      scheduler.onSync(100);
      scheduler.onSync(50);
      await _settle();
      expect(runs, 0);
    });

    test('collapses a burst of events into one sync', () async {
      for (var i = 1; i <= 5; i++) {
        scheduler.onSync(100 + i);
      }
      await _settle();
      expect(runs, 1);
    });

    test('waits for a running sync, then skips if it caught up', () async {
      syncing = true;
      scheduler.onSync(200);
      await _settle();
      expect(runs, 0);
      watermark = 200;
      syncing = false;
      await _settle();
      expect(runs, 0);
    });

    test('waits for a running sync, then syncs if still behind', () async {
      syncing = true;
      scheduler.onSync(300);
      await _settle();
      syncing = false;
      watermark = 200;
      await _settle();
      expect(runs, 1);
    });

    test('requestSync syncs unless a newer sync already finished', () async {
      final now = DateTime.fromMillisecondsSinceEpoch(5000);
      scheduler.requestSync(now: now);
      await _settle();
      expect(runs, 1);

      lastSync = 6000;
      scheduler.requestSync(now: now);
      await _settle();
      expect(runs, 1);
    });
  });

  group('SyncEventStream', () {
    late _FakeFeed feed;
    late List<int> synced;
    late List<bool> connects;
    late SyncEventStream stream;

    setUp(() {
      feed = _FakeFeed();
      synced = [];
      connects = [];
      stream = SyncEventStream(
        clientFactory: feed.client,
        onSync: synced.add,
        onConnected: ({required reconnect}) => connects.add(reconnect),
        baseRetry: const Duration(milliseconds: 5),
        maxBackoff: const Duration(milliseconds: 40),
      );
    });

    tearDown(() => stream.stop());

    test(
      'opens the feed with the login cookie and reports sync events',
      () async {
        stream.start('https://sync.example', 'tok');
        await _settle();
        final request = feed.requests.single;
        expect(
          request.url.toString(),
          'https://sync.example/api/sync/v1/events',
        );
        expect(request.headers['Cookie'], 'id=tok');
        expect(connects, [false]);

        // Kept tiny so the test is not slowed down by the server's 5 s.
        feed.write(
          'retry: 5\n\n: ping\n\nevent: sync\ndata: {"syncedAt": 7}\n\n',
        );
        await _settle();
        expect(synced, [7]);
      },
    );

    test('reconnects after the feed drops and flags the reconnect', () async {
      stream.start('https://sync.example', 'tok');
      await _settle();
      await feed.bodies.last.close();
      await _settle();
      expect(feed.requests, hasLength(2));
      expect(connects, [false, true]);
    });

    test('backs off and retries on 429', () async {
      feed.statuses.addAll([429, 429]);
      stream.start('https://sync.example', 'tok');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(feed.requests.length, 3);
      expect(connects, [false]);
    });

    test('stops on 401 instead of retrying', () async {
      feed.statuses.add(401);
      stream.start('https://sync.example', 'tok');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(feed.requests, hasLength(1));
      expect(stream.isRunning, isFalse);
    });

    test(
      'start with the same login is a no-op; stop ignores late events',
      () async {
        stream.start('https://sync.example', 'tok');
        stream.start('https://sync.example', 'tok');
        await _settle();
        expect(feed.requests, hasLength(1));

        stream.stop();
        feed.write('event: sync\ndata: {"syncedAt": 9}\n\n');
        await _settle();
        expect(synced, isEmpty);
        expect(feed.requests, hasLength(1));
      },
    );
  });
}
