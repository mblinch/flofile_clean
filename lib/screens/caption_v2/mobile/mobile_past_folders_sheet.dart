import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/flofile_storage_service.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/app_styled_dialogs.dart';
import '../data/team_abbrev.dart';

/// Listing label: `YYYY-MM-DD AWAY @ HOME` with short team codes (home last).
String formatPreviousGameLabel(String folderName) {
  final parsed = FloFileStorage.parseGameFolderName(folderName);
  final date = parsed.dateStamp;
  final home = parsed.homeTeam?.trim() ?? '';
  final away = parsed.awayTeam?.trim() ?? '';
  if (date == null) return folderName;
  if (home.isEmpty && away.isEmpty) return date;
  if (away.isEmpty) return '$date ${mlbTeamAbbreviation(home)}';
  if (home.isEmpty) return '$date ${mlbTeamAbbreviation(away)}';
  return '$date ${mlbTeamAbbreviation(away)} @ ${mlbTeamAbbreviation(home)}';
}

/// Result from the mobile past-folders sheet.
enum MobilePastFoldersAction {
  /// User wants the system directory picker.
  browse,

  /// User picked an existing FloFile game folder.
  open,

  /// User deleted folders; caller should refresh if the open folder was removed.
  deleted,
}

class MobilePastFoldersResult {
  const MobilePastFoldersResult._({
    required this.action,
    this.folderPath,
    this.deletedPaths = const [],
  });

  const MobilePastFoldersResult.browse()
      : this._(action: MobilePastFoldersAction.browse);

  const MobilePastFoldersResult.open(String path)
      : this._(action: MobilePastFoldersAction.open, folderPath: path);

  const MobilePastFoldersResult.deleted(List<String> paths)
      : this._(action: MobilePastFoldersAction.deleted, deletedPaths: paths);

  final MobilePastFoldersAction action;
  final String? folderPath;
  final List<String> deletedPaths;
}

/// Bottom sheet: list dated FloFile game folders, open one, or delete.
Future<MobilePastFoldersResult?> showMobilePastFoldersSheet({
  required BuildContext context,
  String? selectedPath,
}) {
  return showModalBottomSheet<MobilePastFoldersResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _MobilePastFoldersSheet(selectedPath: selectedPath),
  );
}

class _MobilePastFoldersSheet extends StatefulWidget {
  const _MobilePastFoldersSheet({this.selectedPath});

  final String? selectedPath;

  @override
  State<_MobilePastFoldersSheet> createState() => _MobilePastFoldersSheetState();
}

class _MobilePastFoldersSheetState extends State<_MobilePastFoldersSheet> {
  List<FloFileGameFolder>? _folders;
  Object? _loadError;
  bool _loading = true;
  final List<String> _deleted = [];
  String? _deletingPath;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final folders = await FloFileStorage.listGameFolders();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _loading = false;
      });
    }
  }

  Future<void> _confirmDelete(FloFileGameFolder folder) async {
    if (_deletingPath != null) return;
    final ok = await showAppConfirmDialog(
      context: context,
      title: 'Delete folder?',
      message:
          'Delete “${folder.name}” and everything inside it? This cannot be undone.',
      cancelLabel: 'Cancel',
      confirmLabel: 'Delete',
    );
    if (ok != true || !mounted) return;

    setState(() => _deletingPath = folder.path);
    try {
      await FloFileStorage.deleteGameFolder(folder.path);
      _deleted.add(folder.path);
      if (!mounted) return;
      setState(() {
        _folders = [
          for (final f in _folders ?? const <FloFileGameFolder>[])
            if (f.path != folder.path) f,
        ];
        _deletingPath = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingPath = null);
      await showAppConfirmDialog(
        context: context,
        title: 'Could not delete',
        message: '$e',
        cancelLabel: 'OK',
        confirmLabel: 'OK',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.72;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: FfTokens.sessionBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: maxH,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: FfTokens.sessionT3.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Previous games',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: FfTokens.sessionTx,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          final deleted = List<String>.from(_deleted);
                          Navigator.of(context).pop(
                            deleted.isEmpty
                                ? null
                                : MobilePastFoldersResult.deleted(deleted),
                          );
                        },
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontWeight: FontWeight.w600,
                            color: FfTokens.sessionT2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Material(
                    color: FfTokens.sessionEl,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.of(context).pop(
                        const MobilePastFoldersResult.browse(),
                      ),
                      child: const SizedBox(
                        height: 48,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              PhosphorIcon(
                                PhosphorIconsRegular.folderOpen,
                                size: 18,
                                color: FfTokens.sessionT2,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Browse files',
                                  style: TextStyle(
                                    fontFamily: FfTokens.fontFamily,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: FfTokens.sessionTx,
                                  ),
                                ),
                              ),
                              PhosphorIcon(
                                PhosphorIconsRegular.caretRight,
                                size: 14,
                                color: FfTokens.sessionT3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    'FLOFILE GAMES',
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: FfTokens.sessionT3,
                    ),
                  ),
                ),
                Expanded(child: _buildList(bottom)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildList(double bottom) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Could not read FloFile folders.\n$_loadError',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 13,
              color: FfTokens.sessionT2,
            ),
          ),
        ),
      );
    }
    final folders = _folders ?? const [];
    if (folders.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No past folders yet.\nNew sessions create dated folders here.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: FfTokens.fontFamily,
              fontSize: 14,
              height: 1.35,
              color: FfTokens.sessionT2,
            ),
          ),
        ),
      );
    }
    final selected = widget.selectedPath;
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + bottom),
      itemCount: folders.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final folder = folders[i];
        final isSelected = selected != null && selected == folder.path;
        return _FolderRow(
          folder: folder,
          selected: isSelected,
          deleting: _deletingPath == folder.path,
          onOpen: () => Navigator.of(context).pop(
            MobilePastFoldersResult.open(folder.path),
          ),
          onDelete: () => unawaited(_confirmDelete(folder)),
        );
      },
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.selected,
    required this.deleting,
    required this.onOpen,
    required this.onDelete,
  });

  final FloFileGameFolder folder;
  final bool selected;
  final bool deleting;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final photos = folder.photoCount == 1
        ? '1 photo'
        : '${folder.photoCount} photos';
    return Material(
      color: selected ? FfTokens.sessionOnSoft : FfTokens.sessionEl,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: deleting ? null : onOpen,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: SizedBox(
            height: 58,
            child: Row(
              children: [
                PhosphorIcon(
                  selected
                      ? PhosphorIconsFill.folder
                      : PhosphorIconsRegular.folder,
                  size: 18,
                  color: selected ? FfTokens.sessionOn : FfTokens.sessionT2,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        formatPreviousGameLabel(folder.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: FfTokens.sessionTx,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        photos,
                        style: const TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: FfTokens.sessionT2,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (deleting)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Delete folder',
                    onPressed: onDelete,
                    icon: const PhosphorIcon(
                      PhosphorIconsRegular.trash,
                      size: 18,
                      color: FfTokens.sessionT3,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
