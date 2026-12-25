import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:romgi/models/models.dart';
import 'package:romgi/services/database_service.dart';
import 'package:romgi/services/download_service.dart';
import 'package:romgi/services/host_adapter.dart';
import 'package:romgi/services/notification_service.dart';
import 'package:romgi/services/nsz_service.dart';
import 'package:romgi/services/rom_database_service.dart';
import 'package:romgi/services/seven_zip_service.dart';
import 'package:romgi/services/storage_service.dart';
import 'package:romgi/services/torrent_service.dart';
import 'package:romgi/seven_zip/seven_zip_api.g.dart';
import 'package:romgi/torrent/torrent_api.g.dart';

const _hash = 'aabbccddeeff00112233445566778899aabbccdd';

class FakeDatabaseService extends Fake implements DatabaseService {
  final Map<String, DownloadTask> rows = {};

  @override
  Future<void> insertDownload(DownloadTask task) async => rows[task.id] = task;

  @override
  Future<void> updateDownload(DownloadTask task) async => rows[task.id] = task;

  @override
  Future<DownloadTask?> getDownload(String id) async => rows[id];

  @override
  Future<List<DownloadTask>> getDownloadsByGroup(String groupId) async => [];

  @override
  Future<List<DownloadTask>> getDownloadsByStatus(DownloadStatus status) async =>
      rows.values.where((t) => t.status == status).toList();
}

class FakeStorageService extends Fake implements StorageService {
  FakeStorageService(this.platformDir);
  final Directory platformDir;

  @override
  Future<Directory> getPlatformDirectory(String platform) async => platformDir;

  @override
  Future<String> getDownloadPath(String platform, String filename) async =>
      p.join(platformDir.path, filename);
}

class FakeNotificationService extends Fake implements NotificationService {
  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> cancelProgressNotification() async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> updateForTask(DownloadTask task) async {}

  @override
  Future<void> showDownloadProgress({
    required String title,
    required double progress,
    required String progressText,
  }) async {}
}

class FakeRomDatabaseService extends Fake implements RomDatabaseService {
  @override
  Future<RomEntry?> getEntry(String slug) async => null;

  @override
  Future<TorrentMetadata?> getTorrentMetadata(String infohash) async => null;
}

class RecordingTorrentService extends Fake implements TorrentService {
  final progress = StreamController<TorrentProgress>.broadcast();
  final errors =
      StreamController<({String infohash, String error})>.broadcast();
  final added =
      <({String? magnet, List<int>? torrentBytes, List<int> fileIndices})>[];

  @override
  Stream<TorrentProgress> get progressStream => progress.stream;

  @override
  Stream<({String infohash, String error})> get errorStream => errors.stream;

  @override
  Future<void> start({required bool seedingEnabled}) async {}

  @override
  Future<String> addTorrent({
    String? magnet,
    List<int>? torrentBytes,
    List<int> fileIndices = const [],
  }) async {
    added.add(
        (magnet: magnet, torrentBytes: torrentBytes, fileIndices: fileIndices));
    return _hash;
  }

  @override
  Future<void> cancel(String infohash) async {}
}

class FakeSevenZipService extends Fake implements SevenZipService {
  final progressController = StreamController<ExtractionProgress>.broadcast();
  bool? emitProgress;

  @override
  Stream<ExtractionProgress> get progressStream => progressController.stream;

  @override
  Future<String> extract(String archivePath, String outputDir) async {
    final entry = File(p.join(outputDir, 'Game.nsp'));
    if (emitProgress == true) {
      progressController.add(ExtractionProgress(
        archivePath: archivePath,
        bytesExtracted: 400,
        totalBytes: 1000,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    entry.writeAsBytesSync(List<int>.filled(16, 3));
    progressController.add(ExtractionProgress(
      archivePath: archivePath,
      bytesExtracted: 1000,
      totalBytes: 1000,
    ));
    return entry.path;
  }
}

class FakeNszService extends Fake implements NszService {
  final progressController = StreamController<int>.broadcast();
  final calls = <String>[];
  bool available = true;
  bool fail = false;

  @override
  Stream<int> get progress => progressController.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<NszConversion> decompress(String input, String output) async {
    calls.add(input);
    progressController.add(50);
    if (fail) throw Exception('nszdec exploded');
    final bytes = List<int>.filled(64, 7);
    await File(output).writeAsBytes(bytes);
    return NszConversion(output: output, size: bytes.length);
  }

  @override
  Future<void> cancel() async {}
}

DownloadLink _torrentLink(String filename, {required int size}) => DownloadLink(
      name: 'rom',
      type: 'Game',
      format: 'nsz',
      url: 'magnet:?xt=urn:btih:$_hash',
      filename: filename,
      host: 'RuTracker',
      size: size,
      sizeStr: '$size B',
      sourceUrl: 'https://rutracker.org/forum/viewtopic.php?t=1',
      sourceId: 'langegen',
      torrentInfohash: _hash,
      torrentFileIndex: 0,
      torrentFilePath: filename,
    );

DownloadTask _task(String id, DownloadLink link) => DownloadTask(
      id: id,
      slug: id,
      title: id,
      platform: 'switch',
      link: link,
      status: DownloadStatus.pending,
      createdAt: DateTime(2026),
    );

TorrentProgress _tProgress(List<TorrentFile> files) => TorrentProgress(
      infohash: _hash,
      name: 'item',
      state: 'downloading',
      totalSize: 0,
      bytesDownloaded: 0,
      downloadRate: 0,
      uploadRate: 0,
      peers: 1,
      seeds: 1,
      error: '',
      files: files,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory platformDir;
  late Directory torrentDir;
  late FakeDatabaseService db;
  late RecordingTorrentService torrents;
  late FakeNszService nsz;
  late FakeSevenZipService sevenZip;
  late DownloadService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('romgi_nsz_test');
    platformDir = Directory(p.join(tempDir.path, 'roms'))..createSync();
    torrentDir = Directory(p.join(tempDir.path, 'support', 'torrents'))
      ..createSync(recursive: true);
    db = FakeDatabaseService();
    torrents = RecordingTorrentService();
    nsz = FakeNszService();
    sevenZip = FakeSevenZipService();

    service = DownloadService(
      db: db,
      romDb: FakeRomDatabaseService(),
      storage: FakeStorageService(platformDir),
      notifications: FakeNotificationService(),
      adapters: HostAdapterRegistry(),
      torrents: torrents,
      sevenZip: sevenZip,
      nsz: nsz,
      dio: Dio(BaseOptions(baseUrl: 'https://host')),
    );
    service.autoDecompressNsz = () => true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter_foreground_task/methods'),
      (call) async {
        switch (call.method) {
          case 'isRunningService':
            return false;
          case 'isIgnoringBatteryOptimizations':
            return true;
          default:
            return true;
        }
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getApplicationSupportDirectory') {
          return p.join(tempDir.path, 'support');
        }
        return tempDir.path;
      },
    );
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter_foreground_task/methods'),
      null,
    );
    torrents.progress.close();
    torrents.errors.close();
    nsz.progressController.close();
    tempDir.deleteSync(recursive: true);
  });

  Future<void> waitFor(bool Function() condition) async {
    for (var i = 0; i < 250 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<DownloadTask> start(DownloadTask task) async {
    db.rows[task.id] = task;
    final done = service.downloadStream
        .firstWhere((t) =>
            t.id == task.id &&
            (t.status == DownloadStatus.completed ||
                t.status == DownloadStatus.failed))
        .timeout(const Duration(seconds: 5));
    service.setMaxConcurrentDownloads(1);
    return done;
  }

  void torrentFileOnDisk(String name, int size) {
    File(p.join(torrentDir.path, name)).writeAsBytesSync(List.filled(size, 1));
  }

  test('decompresses a downloaded .nsz into .nsp and drops the .nsz',
      () async {
    torrentFileOnDisk('Game.nsz', 32);
    final task = _task('t1', _torrentLink('Game.nsz', size: 32));
    final seen = <DownloadTask>[];
    final sub = service.downloadStream.listen(seen.add);

    final resultFuture = start(task);
    await waitFor(() => torrents.added.isNotEmpty);
    torrents.progress.add(_tProgress([
      TorrentFile(
        index: 0,
        path: 'Game.nsz',
        length: 32,
        bytesDownloaded: 32,
        priority: 1,
      ),
    ]));
    final result = await resultFuture;

    expect(result.status, DownloadStatus.completed);
    expect(result.filePath, p.join(platformDir.path, 'Game.nsp'));
    expect(File(result.filePath!).existsSync(), isTrue);
    expect(File(p.join(platformDir.path, 'Game.nsz')).existsSync(), isFalse);
    expect(nsz.calls, hasLength(1));
    await sub.cancel();

    // The UI gets a dedicated "decompressing" state while the NSZ converts.
    final converting =
        seen.where((t) => t.decompressing && t.status == DownloadStatus.extracting);
    expect(converting, isNotEmpty);
    expect(converting.first.statusText, 'Decompressing NSZ...');
    expect(result.decompressing, isFalse);
  });

  test('keeps the .nsz untouched when the setting is off', () async {
    service.autoDecompressNsz = () => false;
    torrentFileOnDisk('Game.nsz', 32);
    final task = _task('t1', _torrentLink('Game.nsz', size: 32));

    final resultFuture = start(task);
    await waitFor(() => torrents.added.isNotEmpty);
    torrents.progress.add(_tProgress([
      TorrentFile(
        index: 0,
        path: 'Game.nsz',
        length: 32,
        bytesDownloaded: 32,
        priority: 1,
      ),
    ]));
    final result = await resultFuture;

    expect(result.status, DownloadStatus.completed);
    expect(result.filePath, p.join(platformDir.path, 'Game.nsz'));
    expect(nsz.calls, isEmpty);
  });

  test('keeps the .nsz when the decoder is unavailable or fails', () async {
    nsz.fail = true;
    torrentFileOnDisk('Game.nsz', 32);
    final task = _task('t1', _torrentLink('Game.nsz', size: 32));

    final resultFuture = start(task);
    await waitFor(() => torrents.added.isNotEmpty);
    torrents.progress.add(_tProgress([
      TorrentFile(
        index: 0,
        path: 'Game.nsz',
        length: 32,
        bytesDownloaded: 32,
        priority: 1,
      ),
    ]));
    final result = await resultFuture;

    expect(result.status, DownloadStatus.completed);
    expect(result.filePath, p.join(platformDir.path, 'Game.nsz'));
    expect(File(result.filePath!).existsSync(), isTrue);
  });

  test('archive extraction reports progress and speed while extracting',
      () async {
    sevenZip.emitProgress = true;
    final zipLink = DownloadLink(
      name: 'rom',
      type: 'Game',
      format: 'zip',
      url: 'https://host/Game.zip',
      filename: 'Game.zip',
      host: 'host',
      size: 32,
      sizeStr: '32 B',
      sourceUrl: 'https://host/',
      sourceId: 'host',
      torrentInfohash: _hash,
      torrentFileIndex: 0,
      torrentFilePath: 'Game.zip',
    );
    torrentFileOnDisk('Game.zip', 32);
    final task = _task('t1', zipLink);
    final seen = <DownloadTask>[];
    final sub = service.downloadStream.listen(seen.add);

    final resultFuture = start(task);
    await waitFor(() => torrents.added.isNotEmpty);
    torrents.progress.add(_tProgress([
      TorrentFile(
        index: 0,
        path: 'Game.zip',
        length: 32,
        bytesDownloaded: 32,
        priority: 1,
      ),
    ]));
    final result = await resultFuture;
    await sub.cancel();

    expect(result.status, DownloadStatus.completed);
    expect(result.decompressing, isFalse);
    final extracting = seen.where((t) =>
        t.status == DownloadStatus.extracting &&
        t.progress > 0 &&
        t.totalBytes == 1000);
    expect(extracting, isNotEmpty);
    expect(extracting.first.progressText, contains('/ 0.0 MB'));
  });

  test('leaves plain .nsp downloads alone', () async {
    torrentFileOnDisk('Game.nsp', 32);
    final task = _task('t1', _torrentLink('Game.nsp', size: 32));

    final resultFuture = start(task);
    await waitFor(() => torrents.added.isNotEmpty);
    torrents.progress.add(_tProgress([
      TorrentFile(
        index: 0,
        path: 'Game.nsp',
        length: 32,
        bytesDownloaded: 32,
        priority: 1,
      ),
    ]));
    final result = await resultFuture;

    expect(result.status, DownloadStatus.completed);
    expect(result.filePath, p.join(platformDir.path, 'Game.nsp'));
    expect(nsz.calls, isEmpty);
  });
}
