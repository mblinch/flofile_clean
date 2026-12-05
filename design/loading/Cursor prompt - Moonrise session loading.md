Replace the spinner on the "Preparing session" / "Loading folder" screen with a moonrise animation whose height tracks the real image-loading progress. As the session loads, a big moon rises from behind a ledge and reveals the photographer's silhouette standing on it. When loading is nearly done, the blue rocket starts orbiting the moon.

Reference: design/loading/FloFile moonrise loading.html. Open it in a browser and copy every drawing detail, coordinate and colour from its source. design/loading/FloFile moonrise loading preview.mp4 shows the motion. In the HTML the rise is timed (0.6–4.2 s). In the app it must follow loading progress.

FILES
- lib/screens/caption_v2/data/caption_v2_controller.dart: add loading progress (see PROGRESS). Don't change any loading logic, ordering or timeouts.
- lib/screens/caption_v2/caption_v2_screen.dart: _SessionLoadingPane. Replace the 32 px CircularProgressIndicator with the moonrise scene and pass it the progress. Keep "Preparing session", the label, the Stop button and _JerseyColorGate exactly as they are.
- New: lib/widgets/flo_moonrise_loader.dart (StatefulWidget + Ticker + CustomPainter).
- Assets, already in assets/images/ (pubspec already includes the folder):
  - loading_moon.png: 800×800, the moon texture from the HTML's MOON canvas, transparent outside the disc.
  - loading_moon_rocket.png: 512×512, the rocket pointing up-right (−45°).
- Don't touch FloBootSplash / FloLoadingRocket. The cold-start splash keeps the rocket lift-off.

PROGRESS (controller)
Add these fields:
- `double sessionLoadProgress = 0;` (0.0–1.0, never goes down within one load).
- `double sessionLoadStageEnd = 0;` (the upper bound of the stage now running).

Add helpers. Neither changes the label. Both call notifyListeners, throttled to at most every 100 ms except when a stage starts:
- `_beginLoadStage(double start, double end)`: sets progress = max(progress, start) and stageEnd = end.
- `_setLoadStageFraction(double f)`: progress = max(progress, start + (end − start) × f.clamp(0, 1)).

Reset progress and stageEnd to 0 wherever sessionLoading is set to true. Set both to 1.0 just before sessionLoading goes false.

Session start (applyStartup) stage bands:
- 0.00–0.10: catalogs + loadRosters.
- 0.10–0.20: loadFolder "Scanning photo folder…" (listing + the completeness check). Fraction = files checked / files listed.
- 0.20–0.40: _finishFolderMetadata + _loadCaptionHistoryForFolder. Bump the fraction at each existing _setSessionLoadingLabel step inside it (about 4 steps).
- 0.40–0.82: _preloadThumbsDuringLoad. Fraction = done / budget. This is the main "images loading" stretch, so update it per wave. If OrientedImageBytes.prefetchAll can report per-file completion cheaply, report per file instead; if not, per wave is fine.
- 0.82–0.92: _warmPreviews ("Preparing preview…").
- 0.92–0.99: _prescanJerseyOcrDuringLoad (skip to 0.99 when OCR is off).
- The jersey-colour gate shows its own screen. Don't move progress while it's open.

Mid-session folder load (loadFolder with blockingLoad), stage bands:
- 0.00–0.25: scan.
- 0.25–0.85: metadata + caption history.
- 0.85–1.00: finish.

Expose progress through the same notifyListeners path as sessionLoadingLabel. Don't add a new ChangeNotifier.

FLO MOONRISE LOADER
`FloMoonriseLoader({required double progress, double stageEnd = 1, bool compact = false})`

Size and placement:
- A square scene. Side = min(available width, 300), or 220 when compact (phone width < kCaptionV2MobileBreakpoint).
- ClipRRect radius 22, plus a 1 px border rgba(255,255,255,.06).
- The painter draws in the HTML's 200×200 stage space: canvas.scale(side / 200).
- In _SessionLoadingPane, the loader replaces the spinner, with 24 px gap before "Preparing session". Allow maxWidth up to 360 as now.

Shown progress (smooth, honest, never stuck):
- Each tick, creepTarget = progress + (stageEnd − progress) × 0.85 × (1 − e^(−stageElapsed / 4 s)).
  - stageElapsed resets whenever `progress` or `stageEnd` changes.
  - This drifts slowly toward the end of the current stage during a long step, but never past it.
- shown += (creepTarget − shown) × (1 − e^(−dt / 0.35 s)).
- shown never decreases. When progress hits 1.0, ease to 1 over ~250 ms.
- k = shown, used directly. Don't apply the HTML's time-based riseK. The moon's height is the progress.

Drawing order (all values from the HTML in stage space):
1. Sky: linear gradient, top #03050B to bottom rgb(6+10k, 9+14k, 18+24k).
2. Stars: port drawStars(t) exactly (85 stars, seed 11, LOOP = 6 s, streaking down-left, twinkle). They run on wall-clock time t, not progress.
3. Rocket when behind the moon (see 6).
4. Moon:
   - MY = lerp(MY_DOWN 234, MY_UP 98, k); centre x 100, radius 76.
   - Halo: radial gradient from r 0.95·MR to 1.9·MR, rgba(200,215,245, 0.10·k) → transparent.
   - Then loading_moon.png drawn into the disc rect (FilterQuality.high).
   - Then a dimming disc rgba(8,14,32,.30) at radius MR + 0.5.
5. Ledge: rect from y 152 down, gradient #0B111B → #04070D, with a 0.9 px rim line at y 152 in rgba(200,218,245,.22).
6. Rocket orbit: port orbitPt/drawRocket.
   - Tilted ellipse: rx 104, ry 24, tilt −12°, one lap per 6 s on wall-clock t.
   - Trail of 14 dots.
   - Scale (0.8 + 0.25·sin θ)·30/512; rotate to the path + 45°.
   - Behind the moon when sin θ < 0, in front otherwise.
   - Alpha ra = clamp((k − 0.85) / 0.10), so it fades in as loading reaches 85–95%, then keeps orbiting.
7. Photographer silhouette:
   - Port drawHero(t) path for path: cape blowing from the neck, legs, V torso, head, fist on hip, monopod, 400 mm lens, arm resting on the lens. Breathe and cape flutter run on wall-clock t.
   - Transform: translate(94, 152) · scale(0.34) · translate(−100, −144).
   - Render it as one flat silhouette. canvas.saveLayer, draw all hero parts in any opaque colour, then drawRect over the layer bounds with BlendMode.srcIn in colour rgb(5+(3−5)k, 8+(5−8)k, 15+(10−15)k), then restore.
   - Before k reaches the figure, the silhouette colour matches the sky behind it. So the photographer is invisible until the moon rises behind them. That reveal is the whole point; keep it.
   - Moonlit rim: draw the same silhouette once more underneath, in rgba(200,215,245, 0.45·k), through ImageFilter.blur(sigma 1.5 / stage scale). Skip the rim when k < 0.02.

Behaviour:
- Frame-rate independent. Use the Ticker's elapsed time for t, and real dt for smoothing.
- Load both images once (precacheImage in didChangeDependencies). Until they're ready, draw without them (no crash, no flash).
- Reduce motion (MediaQuery.disableAnimations):
  - No ticker animation: static stars, no cape flutter, no rocket.
  - The moon still moves to the progress height, so update on progress changes only.
- Dispose the ticker. Use RepaintBoundary around the scene. The painter's shouldRepaint compares the time and k.
- The screen still closes the instant loading finishes. Don't add any delay or minimum display time for the animation.

CHECK
- Open a session on a big card folder (e.g. 1,500+ JPEGs) on macOS and on a phone:
  - The moon starts below the ledge and the screen looks like an empty starry night.
  - It rises steadily as thumbnails warm and keeps creeping during slow steps; it never jumps backwards.
  - The silhouette appears as the moon passes behind it.
  - The rocket arrives near the end.
- A small folder: the moon zips up and the screen closes. No hang, no error.
- Mid-session "Loading folder" on desktop uses the same scene inside the app chrome.
- The jersey-colour gate and the OCR Stop button behave exactly as before.
- Reduce motion shows a still scene with the moon at the progress height.
- flutter analyze passes with no new warnings.
