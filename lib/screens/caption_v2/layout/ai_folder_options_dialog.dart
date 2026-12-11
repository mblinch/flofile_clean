import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/ai_captioner.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';

/// Extra text size for the New Session card and the windows it opens.
const double kSetupTextScale = 1.12;

/// Options for the setup page's "AI-caption whole folder" run.
///
/// Provider and model are the same settings as Preferences → Admin (the
/// API key stays there). The photo limit and extra instructions are only
/// for the whole-folder run.
class AiFolderOptions {
  const AiFolderOptions({this.maxPhotos, this.instructions});

  /// Null: every uncaptioned photo.
  final int? maxPhotos;

  /// Null: none.
  final String? instructions;

  static const keyMaxPhotos = 'ai_folder_max_photos';
  static const keyInstructions = 'ai_folder_instructions';

  static Future<AiFolderOptions> load() async {
    final prefs = await SharedPreferences.getInstance();
    final max = prefs.getInt(keyMaxPhotos) ?? 0;
    final text = prefs.getString(keyInstructions)?.trim() ?? '';
    return AiFolderOptions(
      maxPhotos: max > 0 ? max : null,
      instructions: text.isEmpty ? null : text,
    );
  }

  static Future<void> save({int? maxPhotos, String? instructions}) async {
    final prefs = await SharedPreferences.getInstance();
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
Future<bool> showAiFolderOptionsDialog(BuildContext context) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => const _AiFolderOptionsDialog(),
  );
  return saved ?? false;
}

class _AiFolderOptionsDialog extends StatefulWidget {
  const _AiFolderOptionsDialog();

  @override
  State<_AiFolderOptionsDialog> createState() => _AiFolderOptionsDialogState();
}

class _AiFolderOptionsDialogState extends State<_AiFolderOptionsDialog> {
  bool _loading = true;
  AiProvider _provider = AiProvider.flofile;
  bool _hasKey = true;
  final _model = TextEditingController();
  final _max = TextEditingController();
  final _instructions = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _model.dispose();
    _max.dispose();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await AiCaptionerSettings.load();
    final options = await AiFolderOptions.load();
    if (!mounted) return;
    _model.text = settings.model;
    _max.text = options.maxPhotos?.toString() ?? '';
    _instructions.text = options.instructions ?? '';
    await _pickProvider(settings.provider, keepModel: true);
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _pickProvider(AiProvider p, {bool keepModel = false}) async {
    final key = p.needsKey ? await AiCaptionerSettings.readKey(p) : '';
    final model = keepModel ? null : await AiCaptionerSettings.modelFor(p);
    if (!mounted) return;
    setState(() {
      _provider = p;
      _hasKey = key != null;
      if (model != null) _model.text = model;
    });
  }

  Future<void> _save() async {
    await AiCaptionerSettings.saveProvider(_provider);
    if (_provider.needsKey) {
      await AiCaptionerSettings.saveModel(_provider, _model.text);
    }
    await AiFolderOptions.save(
      maxPhotos: int.tryParse(_max.text.trim()),
      instructions: _instructions.text,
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

  Widget _buildBody() {
    final p = _provider;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          'AI service',
          DropdownButtonFormField<AiProvider>(
            initialValue: p,
            isDense: true,
            dropdownColor: FfTokens.sessionPanel,
            style: _field,
            decoration: _deco(''),
            items: [
              for (final v in AiProvider.values)
                DropdownMenuItem(value: v, child: Text(v.label)),
            ],
            onChanged: (v) {
              if (v != null) _pickProvider(v);
            },
          ),
          note: !p.needsKey
              ? null
              : _hasKey
                  ? 'Uses your ${p.label} key from Preferences → Admin.'
                  : 'No ${p.label} key yet. Add it in Preferences → Admin.',
        ),
        _section(
          'Model',
          p.needsKey
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _model,
                      style: _field,
                      decoration: _deco(p.defaultModel),
                    ),
                    if (p.models.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final m in p.models)
                            ChoiceChip(
                              label: Text(m),
                              selected: _model.text.trim() == m,
                              onSelected: (_) =>
                                  setState(() => _model.text = m),
                              labelStyle: TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 12,
                                color: FfTokens.sessionTx,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                  ],
                )
              : Text('FloFile picks the model.', style: _note),
        ),
        _section(
          'Stop after',
          Row(
            children: [
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _max,
                  style: _field,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(5),
                  ],
                  decoration: _deco('All'),
                ),
              ),
              const SizedBox(width: 10),
              Text('photos', style: _note),
            ],
          ),
          note: 'Leave blank to caption every photo without a caption.',
        ),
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
                                color: FfTokens.accentHover,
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
                            'Runs when the folder opens. Each caption is marked '
                            'for you to check.',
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
                              FilledButton(
                                onPressed: _save,
                                child: const Text('Save'),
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
