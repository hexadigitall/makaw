import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/android_media_access.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  test('legacy read access does not request All Files Access', () {
    expect(
      AndroidMediaAccess.permissionsFor(30, MediaAccessKind.values.toSet()),
      [Permission.storage],
    );
  });
  test('Music asks for only audio on Android 13+', () {
    expect(AndroidMediaAccess.permissionsFor(33, {MediaAccessKind.music}), [
      Permission.audio,
    ]);
  });
  test('visual media stays separate from music', () {
    expect(
      AndroidMediaAccess.permissionsFor(36, {
        MediaAccessKind.video,
        MediaAccessKind.photos,
      }),
      [Permission.videos, Permission.photos],
    );
  });
  test('no selected media action has no permission to request', () {
    expect(AndroidMediaAccess.permissionsFor(36, {}), isEmpty);
  });
}
