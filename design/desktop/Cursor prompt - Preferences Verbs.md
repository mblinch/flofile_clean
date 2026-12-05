Redesign the Verbs page of Preferences (lib/widgets/admin_verb_authoring_editor.dart) to match the Application / Account / Sounds / FTP pages. Mock: ~/Downloads/Desktop Preferences Verbs.html (preview: "Desktop Preferences Verbs preview.jpg").

DO NOT CHANGE FUNCTIONALITY. Every existing action, field, dialog and save path stays and behaves the same. This is layout and styling only, with ONE behaviour change: the verb list in this editor is sorted A–Z across all categories instead of shown one category at a time. Categories still exist and still work exactly as before. Do NOT change the order verbs appear in on the caption screen (VerbSortMode, saved verbOrder, favourites order) — only this editor's list.

0. REUSE the shared parts from the other pages: page header, section/group labels with hairline, card, row hairlines, inputs (nocturneInput, radius 8), toggle, buttons, footer status style.

1. TOP ROW: "Verbs" / "How each action reads in a caption." on the left. Right: the existing sport picker (32px, nocturneInput, sport icon + name + caret) and the existing search (260px, magnifier, placeholder "Search verbs and keywords", "/" key hint). Same search behaviour.

2. PREVIEW: one card, padding 12 16: "PREVIEW" label, then the preview sentence (15px, wraps to two lines if needed — never ellipsis; player name in text colour, the verb with accentSoft highlight, the joiner with a dashed accentBright underline, rest textSecondary), then the existing Single player / Two or more segmented control on the right.

3. MAIN PANE (card filling the remaining height): list on the left (270px, right hairline), editor on the right.

4. VERB LIST
   - Top bar: a category FILTER dropdown, default "All categories" with the count of listed verbs; choosing a category shows only that category (A–Z within it). Next to it a folders icon button that opens a small menu/popover with the existing category actions, unchanged: Add category, Order categories, Rename category, Hide / Show category, Delete category (keep "Keep at least one category." guard). Actions that need a target category apply to the filtered category, or ask which one when the filter is "All".
   - List: all verbs of the sport, sorted A–Z by label (case-insensitive), with small letter dividers (10px w700 tracked textTertiary). Rows 30px: 6px dot (app default = the existing orange, user-made = the existing blue), name 13px w500, gold filled star if favourite, eye-slash + strikethrough + textTertiary if hidden, and the category name right-aligned in 11px textTertiary. Selected: nocturnePanel fill + 2px accent left edge.
   - Keep the existing multi-select (shift/cmd-click) and its "Move selected verbs to" / Delete actions.
   - The list scrolls on its own; the rest of the page doesn't.
   - Footer (top hairline): "+ Add verb" (accentBright) — adds into the filtered category, or the current verb's category when "All" — and the legend "App default / Made by you" with the dots.

5. EDITOR (padding 16 20, gap 14)
   - Title row: verb name 17px w700 + pencil (= Rename verb). Then a chip "in <Category> ▾" (28px, nocturnePanel, 1px rgba(232,238,244,.1) ring) — this is the existing Move to category. Right-aligned: Favourite star (gold when on), then Previous / "2 of 38" / Next (step through the list as currently filtered and sorted A–Z), then Unhide (only on hidden verbs, as now), then Delete (danger colour). Keep all existing tooltips.
   - FORMS group: one card of 48px rows, each = label (130px, 13px w600 textSecondary) + a 44px toggle column (toggle where one exists today: Two or more, Reaction, Teammate recipient; empty otherwise) + the input (flex). Rows: Single player, Two or more, Reaction, Joiner, Teammate recipient. A field whose toggle is off is shown as an outlined, dimmed input (same as Reaction today). Teammate recipient's input is the existing Teammate joiner field: shown dimmed with placeholder "Turn on to add a teammate joiner" when off, editable when on. Same data, same save.
   - KEYWORDS group: one card with the keyword chips (28px, nocturnePanel, ×) and the existing add-keyword input at the end as "+ Add keyword".
   - Keep Duplicate / New verb / admin Publish etc. wherever they exist today; place them as text buttons in the title row if they currently live in this view.

6. FOOTER (52px, top hairline, panel bg): the existing save status on the left ("Saved to your account" with the green dot, or unsaved / error states) and Save on the right.

7. CHECK
   - Every action from before still works: sport switch, search, preview toggle, add/rename/order/hide/delete category, add/rename/favourite/move/unhide/delete verb, multi-select move/delete, prev/next, all form fields and toggles, teammate joiner, keywords, Save and sync status.
   - The caption screen's verb panel order is unchanged.
   - Page fits without page-level scrolling at the default Preferences size; only the verb list scrolls.
   - flutter analyze passes with no new warnings.
