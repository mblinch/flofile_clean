/// Master switch for everything AI: the title bar AI picker, AI captioning,
/// the Claude connector, the New Session "AI captioning" box, and the
/// "Written by Claude" marks. Off hides and stops all of it for
/// everyone, admins included; saved AI settings are left as they were, so
/// turning this back on restores them.
///
/// Jersey number scanning (text recognition) and suggested verbs
/// ([kVerbSuggestionsEnabled]) are separate and stay on.
const bool kAiFeaturesEnabled = false;

/// Suggested verbs and "Write caption" at the top of the Verb Index. Runs on
/// the Mac, admin-only, and still follows the saved Suggest setting.
const bool kVerbSuggestionsEnabled = true;
