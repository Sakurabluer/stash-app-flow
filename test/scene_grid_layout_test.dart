import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stash_mobile/app/theme.dart';
import 'package:stash_mobile/shared/models/scene.dart';
import 'package:stash_mobile/shared/widgets/scene_widgets.dart';

Scene _scene(int index) => Scene.fromJson({
  'id': '$index',
  'title': '示例视频 $index',
  'files': [
    {
      'basename': 'sample-$index.mp4',
      'path': '/media/sample-$index.mp4',
      'duration': 1800,
      'width': 1920,
      'height': 1080,
    },
  ],
  'paths': <String, dynamic>{},
});

void main() {
  for (final size in const [Size(880, 412), Size(360, 640)]) {
    testWidgets('scene grid fits ${size.width.toInt()}x${size.height.toInt()}', (
      tester,
    ) async {
      tester.view.reset();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildStashTheme(),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.5),
              ),
              child: Scaffold(
                body: SceneGrid(scenes: List.generate(9, _scene)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
