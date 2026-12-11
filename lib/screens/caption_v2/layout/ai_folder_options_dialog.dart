import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/ai_captioner.dart';
import '../../../services/preferences_service.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/teal_action_button.dart';

/// Extra text size for the New Session card and the windows it opens.
const double kSetupTextScale = 1.12;

/// Options for the setup page's "AI-caption whole folder" run.
///
/// Two sources, neither asks the user for an API key: FloFile AI (FloFile's
/// own service) or the user's own AI connected through the Claude
/// connector, which runs on their own Claude plan. The photo limit and
/// extra instructions are for FloFile AI runs.
class AiFolderOptions {
  const AiFolderOptions({
    this.maxPhotos,
    this.instructions,
    this.connect = false,
  });

  /// True: the user's own AI captions through the connector, so FloFile
  /// does not run its own AI when the folder opens.
  final bool connect;

  /// Null: every uncaptioned photo.
  final int? maxPhotos;

  /// Null: none.
  final String? instructions;

  static const keyMaxPhotos = 'ai_folder_max_photos';
  static const keyInstructions = 'ai_folder_instructions';
  static const keySource = 'ai_folder_source';

  static Future<AiFolderOptions> load() async {
    final prefs = await SharedPreferences.getInstance();
    final max = prefs.getInt(keyMaxPhotos) ?? 0;
    final text = prefs.getString(keyInstructions)?.trim() ?? '';
    return AiFolderOptions(
      maxPhotos: max > 0 ? max : null,
      instructions: text.isEmpty ? null : text,
      connect: prefs.getString(keySource) == 'connect',
    );
  }

  static Future<void> save({
    int? maxPhotos,
    String? instructions,
    bool connect = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keySource, connect ? 'connect' : 'flofile');
    if (maxPhotos == null || maxPhotos <= 0) {
      await prefs.remove(keyMaxPhotos);
    } else {
      await prefs.setInt(keyMaxPhotos, maxPhotos);
    }
    final text = instructions?.trim() ?? '';
    if (text.isEmpty) {
      await prefs.remove(keyInstructions);
    } else {
      await prefs.setString(keyInstructions, text);
    }
  }
}

/// Returns true when the options were saved.
Future<bool> showAiFolderOptionsDialog(
  BuildContext context, {
  Future<void> Function(AiMode mode)? onAiModeChanged,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _AiFolderOptionsDialog(onAiModeChanged: onAiModeChanged),
  );
  return saved ?? false;
}

class _AiFolderOptionsDialog extends StatefulWidget {
  const _AiFolderOptionsDialog({this.onAiModeChanged});

  final Future<void> Function(AiMode mode)? onAiModeChanged;

  @override
  State<_AiFolderOptionsDialog> createState() => _AiFolderOptionsDialogState();
}

class _AiFolderOptionsDialogState extends State<_AiFolderOptionsDialog> {
  bool _loading = true;
  bool _connect = false;
  bool _letClaudeSave = false;
  final _instructions = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final options = await AiFolderOptions.load();
    final prefs = await PreferencesService.getInstance();
    final letSave = await prefs.getClaudeConnectorSave();
    if (!mounted) return;
    setState(() {
      _connect = options.connect;
      _letClaudeSave = letSave;
      _instructions.text = options.instructions ?? '';
      _loading = false;
    });
  }

  Future<void> _save() async {
    final prefs = await PreferencesService.getInstance();
    if (_connect) {
      await prefs.saveClaudeConnectorSave(_letClaudeSave);
    } else {
      await AiCaptionerSettings.saveProvider(AiProvider.flofile);
    }
    // One AI mode at a time: the connector, or FloFile calling its AI.
    await widget.onAiModeChanged?.call(
      _connect ? AiMode.connector : AiMode.api,
    );
    await AiFolderOptions.save(
      maxPhotos: null,
      instructions: _instructions.text,
      connect: _connect,
    );
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  TextStyle get _label => TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: FfTokens.sessionT3,
      );

  TextStyle get _note => TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 12,
        height: 1.35,
        color: FfTokens.sessionT3,
      );

  InputDecoration _deco(String hint) => InputDecoration(
        isDense: true,
        filled: true,
        hintText: hint,
        hintStyle: TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: 13,
          color: FfTokens.sessionT3,
        ),
        fillColor: Colors.black.withValues(alpha: 0.22),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      );

  TextStyle get _field => TextStyle(
        fontFamily: FfTokens.fontFamily,
        fontSize: 13,
        color: FfTokens.sessionTx,
      );

  Widget _section(String label, Widget child, {String? note}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: _label),
          const SizedBox(height: 6),
          child,
          if (note != null) ...[
            const SizedBox(height: 6),
            Text(note, style: _note),
          ],
        ],
      ),
    );
  }

  Widget _choice({
    required IconData icon,
    required String title,
    required String body,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected
              ? FfTokens.sessionTx.withValues(alpha: 0.55)
              : FfTokens.sessionLn,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected ? FfTokens.sessionTx : FfTokens.sessionT3,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: FfTokens.sessionTx,
                      ),
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    size: 16,
                    color: selected ? FfTokens.sessionTx : FfTokens.sessionT3,
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(body, style: _note),
            ],
          ),
        ),
      ),
    );
  }

  Widget _step(int n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 20,
            child: Text(
              '$n.',
              style: _note.copyWith(color: FfTokens.sessionT2),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: _note.copyWith(color: FfTokens.sessionT2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          'Which AI writes the captions',
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _choice(
                    icon: Icons.auto_awesome_rounded,
                    title: 'Use FloFile AI',
                    body: 'Nothing to set up. FloFile captions the folder '
                        'when it opens.',
                    selected: !_connect,
                    onTap: () => setState(() => _connect = false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _choice(
                    icon: Icons.link_rounded,
                    title: 'Connect your own AI',
                    body: 'Your own Claude captions the folder, on your '
                        'Claude plan, through the FloFile connector.',
                    selected: _connect,
                    onTap: () => setState(() => _connect = true),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_connect) ...[
          _section(
            'How it works',
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _step(1, 'Open the folder in FloFile with Go time.'),
                _step(
                  2,
                  'In the Claude app, ask Claude to caption the photos in '
                  'FloFile.',
                ),
                _step(
                  3,
                  'Claude fills in each caption. Check them as you go.',
                ),
              ],
            ),
          ),
          _section(
            'Saving',
            Row(
              children: [
                Switch(
                  activeThumbColor: FfTokens.sessionBg,
                  activeTrackColor: FfTokens.sessionTx,
                  value: _letClaudeSave,
                  onChanged: (v) => setState(() => _letClaudeSave = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _letClaudeSave
                        ? 'Claude saves each caption into the photo.'
                        : 'Claude fills in captions. You save them.',
                    style: _field,
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          _section(
            'Extra instructions',
            TextField(
              controller: _instructions,
              style: _field,
              minLines: 3,
              maxLines: 6,
              decoration: _deco(
                'For example: Leafs are home. Skip photos with no readable '
                'jersey number.',
              ),
            ),
            note: 'Added to what the AI is told for this run.',
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: MediaQuery.withClampedTextScaling(
          minScaleFactor: kSetupTextScale,
          maxScaleFactor: 3,
          child: Material(
            type: MaterialType.transparency,
            child: FfPanel(
              color: FfTokens.sessionPanel,
              radius: 16,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                child: _loading
                    ? const SizedBox(
                        height: 120,
                        child: Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 16,
                                color: FfTokens.sessionT2,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'AI-caption whole folder',
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: FfTokens.sessionTx,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Each AI caption is marked for you to check.',
                            style: _note,
                          ),
                          const SizedBox(height: 16),
                          Flexible(
                            child: SingleChildScrollView(child: _buildBody()),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(context).pop(false),
                                child: Text(
                                  'Cancel',
                                  style: TextStyle(
                                    fontFamily: FfTokens.fontFamily,
                                    fontWeight: FontWeight.w600,
                                    color: FfTokens.sessionT2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TealActionButton(
                                label: 'Save',
                                icon: const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                onPressed: _save,
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
