import 'dart:io';

import 'admin_service.dart';

/// FloFile's own AI, which runs on an API key: the title bar AI picker, AI
/// captioning and the New Session "AI captioning" box. On for admin accounts
/// only; for everyone else all of it is hidden and stopped, and saved AI
/// settings are left as they were.
///
/// The Claude connector is separate ([kClaudeConnectorAvailable]), and so
/// are jersey number scanning (text recognition) and suggested verbs
/// ([kVerbSuggestionsEnabled]).
bool get kAiFeaturesEnabled => AdminService.isActuallyAdminSync();

/// The Claude connector, for everyone on the Mac: Claude captions on the
/// user's own Claude plan, with no API key. Also the "Written by Claude"
/// marks that tell the photographer which captions to check.
bool get kClaudeConnectorAvailable => Platform.isMacOS || kAiFeaturesEnabled;

/// Suggested verbs and "Write caption" at the top of the Verb Index. Runs on
/// the Mac, admin-only, and still follows the saved Suggest setting.
const bool kVerbSuggestionsEnabled = true;
