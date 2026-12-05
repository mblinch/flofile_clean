Add a small animated running photographer to the Go time button. Reference: design/loading/FloFile runner.html (open in a browser) and "FloFile runner preview.mp4". The drawing code in that HTML (the `leg` and `draw` functions) is the spec — port it 1:1 to a Flutter CustomPainter.

FILES
- New: lib/widgets/flo_runner_icon.dart — `FloRunnerIcon({double size = 24, Color color = const Color(0xFF0A86F5), Color farColor = const Color(0xFF066AD0), bool running = true})`.
- lib/screens/caption_v2/layout/caption_v2_startup_screen.dart — `_GoTimeButton` (around line 8790).

THE WIDGET
- StatefulWidget with a Ticker; t = seconds since start. CustomPainter that draws in a 100×100 box scaled to `size` (canvas.scale(size/100)).
- Port these exactly from the HTML (angles in degrees, measured from straight down, + = forward/right; `limb` draws two joined segments with round caps/joins):
  - stride: p = (t·1.5) mod 1, th = p·2π.
  - bob = −3.2·|sin th|; hip = (40, 58 + bob); lean 22°; shoulder = hip + (sin(lean)·24, −cos(lean)·24).
  - leg(th, width): thigh = 17 + 45·sin(th); knee bend = 14 + 100·max(0, cos(th + 0.55))^1.6; thigh 17 long, shin 17 long; foot 6 long at (shin angle + 95°), stroke 0.85×width.
  - Draw order: cape (far colour) → far leg (th + π, width 6.6, far colour) → far (LEFT) arm carrying a small 70-200, far colour: sw = 14·sin th; upper = −2 + sw, forearm = 55 + sw, lengths 11.5 / 10, width 5; lens at the wrist rotated 16° + 0.8·sw, drawn in FIXED colours (not the figure colour): white barrel+hood as one path (−3,−2.8)(8,−2.8)(8,−3.4)(12.5,−4.4)(12.5,4.4)(8,3.4)(8,2.8)(−3,2.8) filled #F3F2EE with a 0.7 stroke rgba(20,24,28,.45); then in #16191C: camera body rect (−9.5,−3.9, 6.5×7.8) with a 0.6 stroke rgba(235,242,248,.2), rubber zoom ring rect (−3.2,−3.1, 3.6×6.2) right next to the body, one focus ring rect (3.6,−3.1, 1.4×6.2) → torso (line hip→shoulder, width 12.5) → head (circle r 6.6 at shoulder + (4.5, −9)), no hat → near leg (th, width 7.2) → near (RIGHT) arm pumping, opposite to the near leg: upper = 10 − 48·sin th, forearm = upper + 95 (elbow bends forward), lengths 11.5 / 10, width 5.4.
  - Cape: the bezier path from the HTML anchored at the shoulder, fluttering with w1 = sin(t·15)·3 and w2 = sin(t·15 + 1.4)·4.
- Colours: near parts = `color`, far parts (cape, far leg, far arm) = `farColor`. No outlines: each part is a single solid fill, no edge/stroke pass.
- `running: false` → draw the pose at th = 0 and stop the ticker.
- Respect MediaQuery.disableAnimations → static pose.

IN THE GO TIME BUTTON
- Put FloRunnerIcon to the left of the "Go time" label, gap 10: size 22 for compact (32px button), 24 for the 36px desktop button, 30 for the 52px phone button.
- Colour: the rocket blue — color #0A86F5 (near arm, near leg, torso, head), farColor #066AD0 (cape, far leg, far arm). The camera keeps its own fixed colours (black body, white lens, black rings).
- Only runs when the button is enabled and the app is ready (`widget.enabled && !widget.loading`); when disabled, show the static pose at the label's disabled opacity; while `loading`, keep the current loading behaviour.
- On hover, speed the stride up 1.4× (pass a speed factor) — optional nice touch.
- Don't change the button's size, gradient, border, glow, label or shortcut.

CHECK
- Desktop (32/36px) and phone (52px) Go time buttons show the runner looping smoothly next to the label; it's crisp at all three sizes.
- Disabled → still figure; reduce motion → still figure.
- No layout shift in the button; flutter analyze passes with no new warnings.
