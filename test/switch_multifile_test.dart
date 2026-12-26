import 'package:flutter_test/flutter_test.dart';
import 'package:romgi/models/download_link.dart';
import 'package:romgi/models/download_task.dart';

void main() {
  group('multi-file Switch link', () {
    final link = DownloadLink(
      name: 'Animal Crossing',
      type: 'Game',
      format: 'nsp',
      url: 'magnet:?xt=urn:btih:abc',
      filename: 'Animal Crossing 123.nsp',
      host: 'RuTracker',
      size: 100,
      sizeStr: '100 B',
      sourceUrl: '',
      torrentInfohash: 'abc',
      torrentFileIndices: const [0, 1, 2],
    );

    test('DownloadLink JSON keeps the selected file indices', () {
      final json = link.toJson();
      expect(json['torrent_file_indices'], [0, 1, 2]);
      final back = DownloadLink.fromJson(json);
      expect(back.torrentFileIndices, [0, 1, 2]);
    });

    test('copyWith carries the indices through unchanged', () {
      final copy = link.copyWith(filename: 'other.nsp');
      expect(copy.torrentFileIndices, [0, 1, 2]);
      final selected = link.copyWith(torrentFileIndices: [3]);
      expect(selected.torrentFileIndices, [3]);
    });

    test('DownloadTask map round-trips the indices', () {
      final task = DownloadTask(
        id: 't1',
        slug: 'acnh-switch-1',
        title: 'Animal Crossing',
        platform: 'switch',
        link: link,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );
      final map = task.toMap();
      expect(map['link_torrent_file_indices'], '[0,1,2]');
      final back = DownloadTask.fromMap({
        ...map,
        'created_at': 0,
      });
      expect(back.link.torrentFileIndices, [0, 1, 2]);
    });

    test('single-file links leave the indices empty', () {
      final single = link.copyWith();
      final plain = DownloadLink(
        name: single.name,
        type: single.type,
        format: single.format,
        url: single.url,
        filename: single.filename,
        host: single.host,
        size: single.size,
        sizeStr: single.sizeStr,
        sourceUrl: single.sourceUrl,
        torrentInfohash: 'abc',
        torrentFileIndex: 4,
      );
      expect(plain.torrentFileIndices, isNull);
      expect(plain.toJson().containsKey('torrent_file_indices'), isFalse);
      expect(DownloadLink.fromJson(plain.toJson()).torrentFileIndices, isNull);
    });
  });
}
