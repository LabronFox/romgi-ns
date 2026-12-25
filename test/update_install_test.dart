import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:romgi/services/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.caprado.romgi/install');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('installApk passes the path through and reports the OS answer',
      () async {
    String? gotPath;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'installApk') {
        gotPath = (call.arguments as Map)['path'] as String?;
        return true;
      }
      return null;
    });

    final ok = await UpdateService().installApk('/tmp/update.apk');
    expect(ok, isTrue);
    expect(gotPath, '/tmp/update.apk');
  });

  test('installApk returns false when the OS refused (permission off)',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'installApk') return false;
      return null;
    });

    final ok = await UpdateService().installApk('/tmp/update.apk');
    expect(ok, isFalse);
  });

  test('canInstallPackages reads the native answer', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canInstall') return false;
      return null;
    });
    expect(await UpdateService().canInstallPackages(), isFalse);

    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canInstall') return true;
      return null;
    });
    expect(await UpdateService().canInstallPackages(), isTrue);
  });
}
