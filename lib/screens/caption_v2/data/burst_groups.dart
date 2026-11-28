import '../../../utils/burst_chain_helper.dart';

/// Default burst gap for caption V2 (~2s as specified for the redesign).
const Duration kCaptionV2BurstGap = Duration(seconds: 2);

/// Partition [orderedPaths] into burst groups where a gap > [maxGap] starts a
/// new group. Additive helper — does not change [burstChainAdjacentInList].
List<List<String>> groupFramesIntoBursts(
  List<String> orderedPaths,
  Map<String, DateTime> captureByPath, {
  Duration maxGap = kCaptionV2BurstGap,
}) {
  if (orderedPaths.isEmpty) return const [];
  final groups = <List<String>>[];
  var current = <String>[orderedPaths.first];

  for (var i = 1; i < orderedPaths.length; i++) {
    final prev = orderedPaths[i - 1];
    final next = orderedPaths[i];
    final tPrev = captureByPath[prev];
    final tNext = captureByPath[next];
    final split = tPrev == null ||
        tNext == null ||
        tNext.difference(tPrev) > maxGap;
    if (split) {
      groups.add(current);
      current = <String>[next];
    } else {
      current.add(next);
    }
  }
  groups.add(current);
  return groups;
}

/// Full coherent burst containing [anchorPath] using the V2 gap.
///
/// Walks earlier and later neighbors while adjacent capture gaps stay
/// ≤ [maxGap]. Save-to-Burst may still write only a checked subset.
List<String> burstChainFromAnchor(
  List<String> orderedPaths,
  String anchorPath,
  Map<String, DateTime> captureByPath, {
  Duration maxGap = kCaptionV2BurstGap,
}) {
  return burstChainAdjacentInList(
    orderedPaths,
    anchorPath,
    captureByPath,
    maxGap: maxGap,
  );
}

/// Save-to-Burst popover order: [currentPath] first (Original), then every
/// other frame in [chain] order — including frames before current in capture
/// time.
///
/// [exclude] paths (e.g. already captioned) are omitted from the extras.
/// [currentPath] is always kept as Original even if it is in [exclude].
List<String> burstChainForSaveDock(
  List<String> chain,
  String currentPath, {
  Set<String> exclude = const {},
}) {
  if (chain.isEmpty) return const [];
  final extras = <String>[
    for (final path in chain)
      if (path != currentPath && !exclude.contains(path)) path,
  ];
  return <String>[currentPath, ...extras];
}

/// Non-Original thumbs that start checked in the Save-to-Burst popover.
///
/// [dockPaths] must already be [burstChainForSaveDock] order (index 0 =
/// current). Includes every remaining frame — earlier and later.
Set<String> defaultCheckedBurstExtras(List<String> dockPaths) {
  if (dockPaths.length <= 1) return <String>{};
  return dockPaths.skip(1).toSet();
}

/// Paths written by Save-to-Burst: Original ([dockPaths].first) plus each
/// extra that remains in [checkedExtras], preserving dock order.
///
/// Deselected extras are omitted — callers must not write those paths.
List<String> resolveBurstSaveTargets({
  required List<String> dockPaths,
  required Set<String> checkedExtras,
}) {
  if (dockPaths.isEmpty) return const [];
  return <String>[
    dockPaths.first,
    for (final path in dockPaths.skip(1))
      if (checkedExtras.contains(path)) path,
  ];
}

/// Default write set: Original + every other coherent-burst frame.
List<String> defaultBurstSaveTargetsFromDock(List<String> dockPaths) {
  return resolveBurstSaveTargets(
    dockPaths: dockPaths,
    checkedExtras: defaultCheckedBurstExtras(dockPaths),
  );
}

/// Whether landing on [path] inside [chain] should play the burst chirp.
///
/// Quiet when [path] itself is already captioned/saved, or when any other
/// frame in the same burst already has a caption — e.g. a leftover that was
/// deselected from Save to Burst while its neighbors were written.
bool shouldPlayBurstDetectionSound({
  required String? path,
  required List<String> chain,
  required Set<String> captionedOrSaved,
}) {
  if (path == null || chain.length < 2) return false;
  if (captionedOrSaved.contains(path)) return false;
  for (final other in chain) {
    if (other == path) continue;
    if (captionedOrSaved.contains(other)) return false;
  }
  return true;
}
