import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/screens/caption_v2/data/burst_groups.dart';

void main() {
  test('burst chain includes earlier and later frames within the gap', () {
    final paths = ['/one.jpg', '/two.jpg', '/three.jpg', '/four.jpg'];
    final start = DateTime(2026, 9, 7, 12);
    final captures = {
      '/one.jpg': start,
      '/two.jpg': start.add(const Duration(seconds: 1)),
      '/three.jpg': start.add(const Duration(seconds: 2)),
      '/four.jpg': start.add(const Duration(seconds: 5)),
    };

    expect(
      burstChainFromAnchor(paths, '/two.jpg', captures),
      ['/one.jpg', '/two.jpg', '/three.jpg'],
    );
    expect(
      burstChainFromAnchor(paths, '/one.jpg', captures),
      ['/one.jpg', '/two.jpg', '/three.jpg'],
    );
  });

  test('burst chain stops when adjacent capture metadata is missing', () {
    final paths = ['/one.jpg', '/two.jpg', '/three.jpg'];
    final captures = {
      '/one.jpg': DateTime(2026, 9, 7, 12),
      '/three.jpg': DateTime(2026, 9, 7, 12, 0, 1),
    };

    expect(
      burstChainFromAnchor(paths, '/one.jpg', captures),
      ['/one.jpg'],
    );
  });

  test('equal-timestamp adjacent frames are one burst from any anchor', () {
    final paths = [
      '/73292.jpg',
      '/73293.jpg',
      '/73297.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ];
    final captured = DateTime(2026, 7, 22, 19, 16, 43);
    final captures = {
      for (final path in paths) path: captured,
    };

    expect(
      burstChainFromAnchor(paths, '/73292.jpg', captures),
      paths,
    );
    expect(
      burstChainFromAnchor(paths, '/73293.jpg', captures),
      paths,
    );
    expect(
      burstChainFromAnchor(paths, '/73297.jpg', captures),
      paths,
    );
    expect(
      burstChainFromAnchor(paths, '/73300.jpg', captures),
      paths,
    );
  });

  test('save-to-burst defaults include earlier frames; deselected omitted', () {
    final paths = [
      '/73292.jpg',
      '/73293.jpg',
      '/73297.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ];
    final captured = DateTime(2026, 7, 22, 19, 16, 43);
    final captures = {for (final path in paths) path: captured};
    const current = '/73297.jpg';

    final chain = burstChainFromAnchor(paths, current, captures);
    expect(chain, paths);

    final dock = burstChainForSaveDock(chain, current);
    expect(dock.first, current);
    expect(dock, contains('/73292.jpg'));
    expect(dock, [
      '/73297.jpg',
      '/73292.jpg',
      '/73293.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ]);

    final checked = defaultCheckedBurstExtras(dock);
    expect(checked, {
      '/73292.jpg',
      '/73293.jpg',
      '/73299.jpg',
      '/73300.jpg',
    });
    expect(checked.contains(current), isFalse);

    final allTargets = resolveBurstSaveTargets(
      dockPaths: dock,
      checkedExtras: checked,
    );
    expect(allTargets, [
      '/73297.jpg',
      '/73292.jpg',
      '/73293.jpg',
      '/73299.jpg',
      '/73300.jpg',
    ]);
    expect(
      defaultBurstSaveTargetsFromDock(dock),
      allTargets,
    );

    // Deselecting one earlier and one later frame must omit them.
    final partial = resolveBurstSaveTargets(
      dockPaths: dock,
      checkedExtras: {
        '/73293.jpg',
        '/73299.jpg',
      },
    );
    expect(partial, ['/73297.jpg', '/73293.jpg', '/73299.jpg']);
    expect(partial, isNot(contains('/73292.jpg')));
    expect(partial, isNot(contains('/73300.jpg')));
  });

  test('save-to-burst dock omits already-captioned frames but keeps current',
      () {
    final chain = [
      '/a.jpg',
      '/b.jpg',
      '/c.jpg',
      '/d.jpg',
    ];
    const current = '/b.jpg';
    final dock = burstChainForSaveDock(
      chain,
      current,
      exclude: {'/a.jpg', '/d.jpg'},
    );
    expect(dock, ['/b.jpg', '/c.jpg']);
    expect(dock, isNot(contains('/a.jpg')));
    expect(dock, isNot(contains('/d.jpg')));

    // Current stays even when listed in exclude.
    final dockCurrentCaptioned = burstChainForSaveDock(
      chain,
      current,
      exclude: {'/a.jpg', '/b.jpg', '/d.jpg'},
    );
    expect(dockCurrentCaptioned, ['/b.jpg', '/c.jpg']);
  });

  test('equal-timestamp group still splits when an adjacent gap exceeds max', () {
    final paths = [
      '/a.jpg',
      '/b.jpg',
      '/c.jpg',
      '/d.jpg',
      '/e.jpg',
    ];
    final start = DateTime(2026, 7, 22, 19, 16, 43);
    final captures = {
      '/a.jpg': start,
      '/b.jpg': start,
      '/c.jpg': start.add(const Duration(seconds: 3)),
      '/d.jpg': start.add(const Duration(seconds: 3)),
      '/e.jpg': start.add(const Duration(seconds: 3)),
    };

    expect(
      burstChainFromAnchor(paths, '/a.jpg', captures),
      ['/a.jpg', '/b.jpg'],
    );
    expect(
      burstChainFromAnchor(paths, '/d.jpg', captures),
      ['/c.jpg', '/d.jpg', '/e.jpg'],
    );
  });

  test('burst chirp stays quiet for leftover when neighbors are captioned', () {
    const chain = ['/a.jpg', '/b.jpg', '/c.jpg', '/d.jpg'];

    // Fresh burst — chirp.
    expect(
      shouldPlayBurstDetectionSound(
        path: '/a.jpg',
        chain: chain,
        captionedOrSaved: const {},
      ),
      isTrue,
    );

    // Current frame already saved — quiet.
    expect(
      shouldPlayBurstDetectionSound(
        path: '/a.jpg',
        chain: chain,
        captionedOrSaved: {'/a.jpg'},
      ),
      isFalse,
    );

    // Deselected middle leftover; neighbors written — quiet on return.
    expect(
      shouldPlayBurstDetectionSound(
        path: '/c.jpg',
        chain: chain,
        captionedOrSaved: {'/a.jpg', '/b.jpg', '/d.jpg'},
      ),
      isFalse,
    );
  });
}
