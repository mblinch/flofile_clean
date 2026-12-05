Restyle the Caption page of Preferences (the embedded caption layout editor in lib/widgets/caption_layout_builder_dialog.dart, embedded: true) to match the Application / Account / Sounds / FTP / Verbs pages. Mock: ~/Downloads/Desktop Preferences Caption.html (preview: "Desktop Preferences Caption preview.jpg").

DO NOT CHANGE FUNCTIONALITY. Look only. Same fields, same token behaviour (click a token for its options, prefix/suffix, case, custom creator/credit, separators), same Insert field palette, same Player output options, same saving behaviour when leaving the section. Only touch the embedded (Preferences) layout; leave the standalone dialog, the New Session embed (_isSessionStartupEmbed) and adminMode as they are.

0. REUSE the shared parts from the other pages: page header, section label, card, row hairlines, segmented control style (selected = accentSoft fill + 1px accent ring). Page padding 22 28 24, gap 18.

1. HEADER: "Caption" / "How your caption is put together, and how players read in it."

2. PREVIEW: its own card (padding 14 18 16) with a "PREVIEW" label, then the live preview sentence at 15.5px / 24px, wrapping. Keep the current colouring: field values and the generated caption in text colour, typed text (at / on / in / Photo by…) in textSecondary.

3. BELOW: two columns, gap 16, top-aligned.
   a. STRUCTURE (flex): section label "STRUCTURE" with "+ Insert field" as an accentBright text link at the right end of the label row (same action as now). Card sized to its content — no big empty box — with the token flow inside (padding 14 16, gap 7 vertical / 4 horizontal):
      - Field tokens: 30px tall, radius 7, nocturnePanel fill, 1px inset rgba(90,142,171,.45), 13px w600 text colour. Upper-case format tokens keep showing in capitals (CITY, MONTH) with .03em tracking.
      - The App-generated caption token: same shape, warm text (#E8763A), 1px inset rgba(232,118,58,.55), fill rgba(232,118,58,.07).
      - Typed text / punctuation between tokens: 14px textSecondary, no box.
      - Under the tokens, a hairline and a small legend (11.5px textTertiary): "Field" (blue outline swatch), "Your caption" (orange swatch), "at Typed text".
   b. PLAYER OUTPUT (390px): section label "PLAYER OUTPUT", one card with five 52px rows (hairlines between): icon tile + name (13.5px w600) on the left, the existing two-way control on the right (186px wide, 28px segments):
      - Team (users icon): Before name | After name
      - Number (hash): #99 | (99)
      - Position (crosshair): On | Off
      - Spelling (text-aa): American | International
      - Accents (text-t): Keep | Remove

4. CHECK
   - Every token can still be clicked, edited, reordered/removed exactly as before; Insert field works; all five Player output settings save and update the preview.
   - The standalone caption layout dialog and the New Session embed look and behave unchanged.
   - Page fits without scrolling at the default Preferences size (the structure card grows if the user adds many tokens; only then does the page scroll).
   - flutter analyze passes with no new warnings.
