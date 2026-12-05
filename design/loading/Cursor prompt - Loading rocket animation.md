Replace the logo + spinner in the boot splash with an animated rocket loading screen. Reference: design/loading/FloFile loading hero.html (open it in a browser — this is exactly what it should look like and how it should move) and design/loading/FloFile loading hero preview.mp4.

FILES
- lib/widgets/flo_boot_splash.dart — FloBootSplash (used by main.dart's FloBootSplashApp, app_auth_shell.dart and photographer_profile_dialog.dart). Keep its signature (message), the AnnotatedRegion and the nocturneBg Scaffold.
- New: lib/widgets/flo_loading_rocket.dart — the animation widget.
- Assets (already in assets/images/, which pubspec already includes): loading_rocket.png, loading_hero.png, loading_cape.png. All three are 1024×1224 with the SAME frame, so they stack exactly on top of each other (rocket at the bottom, cape, then hero on top). Don't crop or reposition them individually.

LAYOUT (FloBootSplash)
- Full-screen Stack on nocturneBg:
  1. FloLoadingRocket filling the screen (it paints the stars, clouds and smoke itself and positions the rocket).
  2. Bottom-centred, 7% of the height from the bottom: "FloFile Captions" (20px w700, nocturneTx), then `message` (13px, nocturneT2, letter-spacing .04em, default text "Getting your game ready…" when message is the default 'Loading'), then a 180×4 rounded track (white 12%) with a 40%-wide bar sliding left→right every 1.4 s (gradient #5A8EAB → #9FD3EE). This text block fades in (800 ms) at t = 3.0 s.
- Remove the static logo and the CircularProgressIndicator.

FLO LOADING ROCKET (StatefulWidget + Ticker/AnimationController, repaint with a CustomPainter for the background effects; rocket layers as Image.asset in a Stack positioned by Transform)
Rocket size: frame width = min(42% of the shortest screen side, 330 logical px); height = width × 1224/1024. Centred, then offset as below. Use FilterQuality.high.

Timeline (t in seconds since the widget first appears):
- 0.0–0.9 "on the pad": rocket sits low-left at offset (−16% W, +30% H). Shake ±2 px random each frame.
- 0.9–2.6 "lift-off": ease-in-out from that offset to (0, −7% H). Shake fades out by 1.6 s.
- After 2.6: gentle loop — bob y = sin(t·2.2)·6 px, sway x = sin(t·1.3)·4 px. This runs forever while loading.
- space = easeInOut((t − 1.2)/3.0) clamped 0–1 (sky→space progress); speed = lerp(0.2, 1, (t − 0.9)/2.2 clamped).
- World travels down-left (direction (−0.707, +0.707)); the rocket points up-right.

Background effects (CustomPainter, transparent background — do NOT paint a sky; the splash's nocturneBg shows through):
- Clouds (6, created at random positions, radius 40–110): three overlapping circles + a rounded base each, colour rgba(200,216,230, 0.5 × (1 − space)), drifting down-left at speed × s × 14 px/frame(60fps-normalised). They fade out as space → 1.
- Stars (170): random positions over 160% of the screen, depth z 0.1–1. Move down-left at speed × z × 9. Draw as short streaks: length 2 + speed·z²·20 along the travel direction, stroke width 2z, round caps, colour rgba(140,175,215, a) with a = clamp((space − 0.5)/0.5) × (0.35 + 0.65z) × twinkle (0.75 + 0.25·sin(t·3 + seed)). Wrap around when they leave the screen.
- Exhaust puffs from the nozzle. The nozzle is at (256, 968) in the 1024×1224 asset frame — convert to screen using the rocket's current rect. Spawn 2 per frame before t = 0.9, then 3–4. Each puff: velocity along the travel direction × (2–5) × (0.6 + speed) plus a little random spread, radius lerp(6,3,space) + random, grows lerp(0.9,0.25,space) per frame, life 1 → 0 decaying lerp(0.022,0.06,space) per frame. Hot puffs (life > 0.8): rgba(255, 150–240, 120, life × 0.55). Otherwise rgba(160,182,204, life × 0.45).
- Nozzle glow: radial gradient at the nozzle, radius 70 × (rocket width/512) × flicker (0.85–1.15 random each frame): rgba(255,240,200,.75) → rgba(120,190,255,.35) at 35% → transparent.
- Draw order: clouds and stars, then puffs, then glow, then the rocket layers on top.

Rocket layers (same rect, stacked): loading_rocket.png, then loading_cape.png, then loading_hero.png.
- Cape flutter: rotate loading_cape.png by sin(t·9)·4° around the shoulder pivot at (530, 210) in the asset frame (Alignment computed from that point). Keep it subtle.
- Soft drop shadow under the rocket: 0 18 30 rgba(0,0,0,.35) (a blurred shadow layer or BoxShadow-equivalent on an Image is fine; skip if costly).

Behaviour
- Animations must be frame-rate independent (scale per-frame values by dt × 60).
- If MediaQuery.disableAnimations (reduce motion) is on: show the rocket centred and still, no stars/puffs/shake, and keep the progress bar.
- Dispose the ticker when the splash goes away. Nothing else in the app changes.

CHECK
- Cold start on macOS and on a phone: rocket lifts off, clouds pass, stars appear, then it keeps flying with the photographer's cape flapping until the app is ready.
- Looks the same as the reference HTML on the app's dark background.
- Reduce motion shows the still version.
- flutter analyze passes with no new warnings.
