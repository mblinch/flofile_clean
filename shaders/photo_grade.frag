#version 460 core

#include <flutter/runtime_effect.glsl>

// Camera Raw–style grade. Keep formulas in sync with photo_adjustments.dart
// and constants in photo_adjust_config.dart.
//
// Pipeline (linear RGB):
//   1 sRGB→linear  2 WB  3 Exposure  4 Contrast
//   5 Highlights/Shadows (mask)  6 Whites/Blacks
//   7 Vibrance/Saturation  8 Soft shoulder
//   9 linear→sRGB  10 ordered dither
//
// Impeller/Metal: each `uniform float` is its own buffer binding (max 31).
// Pack into vec4s so compilation succeeds on iOS. Dart setFloat order matches
// the macros below (66 values + 2 pad → 17×vec4).

uniform vec4 uPack0;  // dest L/T/W/H
uniform vec4 uPack1;  // temp, tint, exposure, contrast
uniform vec4 uPack2;  // highlights, shadows, whites, blacks
uniform vec4 uPack3;  // vibrance, saturation, hasMask, debugMask
uniform vec4 uPack4;  // dither, crop L/T/W
uniform vec4 uPack5;  // crop H, temp±, tint+
uniform vec4 uPack6;  // tint-, contrast pivot/strengthLo/strengthHi
uniform vec4 uPack7;  // contrast fade Lo/Hi, hi mask Lo/Hi
uniform vec4 uPack8;  // hi fade Lo/Hi, hi strength Neg/Pos
uniform vec4 uPack9;  // sh maskPower, fade Lo/Hi, strength Pos
uniform vec4 uPack10; // sh strength Neg, whites mask Lo/Hi, fade Lo
uniform vec4 uPack11; // whites fade Hi, amount, blacks end, maskPower
uniform vec4 uPack12; // blacks amount ±, vibrance amount ±
uniform vec4 uPack13; // vib chroma fade Lo/Hi, floorNeg, sat amount Pos
uniform vec4 uPack14; // sat amount Neg, sat chroma fade Lo/Hi, skin hue center
uniform vec4 uPack15; // skin hue width, skin vib scale, shoulder knee/room
uniform vec4 uPack16; // ditherAmp, maskBlend, pad, pad

#define uDestLeft           uPack0.x
#define uDestTop            uPack0.y
#define uDestWidth          uPack0.z
#define uDestHeight         uPack0.w
#define uTemperature        uPack1.x
#define uTint               uPack1.y
#define uExposure           uPack1.z
#define uContrast           uPack1.w
#define uHighlights         uPack2.x
#define uShadows            uPack2.y
#define uWhites             uPack2.z
#define uBlacks             uPack2.w
#define uVibrance           uPack3.x
#define uSaturation         uPack3.y
#define uHasMask            uPack3.z
#define uDebugMask          uPack3.w
#define uDither             uPack4.x
#define uCropLeft           uPack4.y
#define uCropTop            uPack4.z
#define uCropWidth          uPack4.w
#define uCropHeight         uPack5.x
#define uTempStrengthPos    uPack5.y
#define uTempStrengthNeg    uPack5.z
#define uTintStrengthPos    uPack5.w
#define uTintStrengthNeg    uPack6.x
#define uContrastPivot      uPack6.y
#define uContrastStrengthLo uPack6.z
#define uContrastStrengthHi uPack6.w
#define uContrastFadeLo     uPack7.x
#define uContrastFadeHi     uPack7.y
#define uHiMaskLo           uPack7.z
#define uHiMaskHi           uPack7.w
#define uHiFadeLo           uPack8.x
#define uHiFadeHi           uPack8.y
#define uHiStrengthNeg      uPack8.z
#define uHiStrengthPos      uPack8.w
#define uShMaskPower        uPack9.x
#define uShFadeLo           uPack9.y
#define uShFadeHi           uPack9.z
#define uShStrengthPos      uPack9.w
#define uShStrengthNeg      uPack10.x
#define uWhitesMaskLo       uPack10.y
#define uWhitesMaskHi       uPack10.z
#define uWhitesFadeLo       uPack10.w
#define uWhitesFadeHi       uPack11.x
#define uWhitesAmount       uPack11.y
#define uBlacksEnd          uPack11.z
#define uBlacksMaskPower    uPack11.w
#define uBlacksAmountPos    uPack12.x
#define uBlacksAmountNeg    uPack12.y
#define uVibranceAmountPos  uPack12.z
#define uVibranceAmountNeg  uPack12.w
#define uVibChromaFadeLo    uPack13.x
#define uVibChromaFadeHi    uPack13.y
#define uVibChromaFloorNeg  uPack13.z
#define uSaturationAmountPos uPack13.w
#define uSaturationAmountNeg uPack14.x
#define uSatChromaFadeLo    uPack14.y
#define uSatChromaFadeHi    uPack14.z
#define uSkinHueCenter      uPack14.w
#define uSkinHueWidth       uPack15.x
#define uSkinVibranceScale  uPack15.y
#define uShoulderKnee       uPack15.z
#define uShoulderRoom       uPack15.w
#define uDitherAmp          uPack16.x
#define uMaskBlend          uPack16.y

uniform sampler2D uTex;
uniform sampler2D uMask;

out vec4 fragColor;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);

float srgbToLinear(float c) {
  // Piecewise sRGB EOTF — not pow(c, 2.2).
  return (c <= 0.04045) ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
}

float linearToSrgb(float c) {
  if (c <= 0.0) return 0.0;
  return (c <= 0.0031308) ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055;
}

float gradeSmoothstep(float edge0, float edge1, float x) {
  float t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

// Unpack ~16-bit value stored in R/G of the mask texture.
float unpackMask(vec4 texel) {
  return (texel.r * 255.0 * 256.0 + texel.g * 255.0) / 65535.0;
}

vec3 whiteBalance(vec3 c, float temperature, float tint) {
  if (abs(temperature) < 1e-6 && abs(tint) < 1e-6) return c;
  float tempStrength = (temperature < 0.0) ? uTempStrengthNeg : uTempStrengthPos;
  float tintStrength = (tint < 0.0) ? uTintStrengthNeg : uTintStrengthPos;
  vec3 gain = vec3(
    max(1.0 + tempStrength * temperature, 1e-4),
    max(1.0 - tintStrength * tint, 1e-4),
    max(1.0 - tempStrength * temperature, 1e-4)
  );
  // Renormalize so overall luminance is preserved.
  float y = dot(gain, kLuma);
  gain /= max(y, 1e-4);
  return c * gain;
}

// Contrast: ACR-shaped log2 S-curve (stronger below pivot, fade in highlights).
vec3 applyContrast(vec3 c, float amount) {
  if (abs(amount) < 1e-6) return c;
  float y = dot(max(c, 0.0), kLuma);
  if (y <= 1e-8) return c;
  float stops = log2(y / uContrastPivot);
  float strength = (stops < 0.0) ? uContrastStrengthLo : uContrastStrengthHi;
  float fade = 1.0 - gradeSmoothstep(uContrastFadeLo, uContrastFadeHi, y);
  float shaped = stops * (1.0 + strength * fade * amount);
  float y2 = max(0.0, uContrastPivot * exp2(shaped));
  return c * (y2 / y);
}

vec3 applyLocalTone(vec3 c, float mask01, float highlights, float shadows) {
  if (abs(highlights) < 1e-6 && abs(shadows) < 1e-6) return c;
  // Anchor H/S weights to this pixel's own luma so guided-filter bleed
  // can't ring bright ice around a shadow (Highlights− or Shadows+).
  float yLin = dot(max(c, 0.0), kLuma);
  float y = linearToSrgb(clamp(yLin, 0.0, 1.0));
  // Highlights−: keep bright pixels bright in the mask (full recover).
  // Highlights+: don't push into darks from bright-mask bleed.
  float hiMask = (highlights < 0.0) ? max(mask01, y) : min(mask01, y);
  // Shadows+: use local luma only so soft penumbrae on ice don't pick up a
  // guided-filter plateau and glow. Shadows− still rejects bright-mask bleed.
  float shMask = (shadows > 0.0) ? y : max(mask01, y);
  // ACR-like lobe: soft brights, fade before specular white.
  float hiW = gradeSmoothstep(uHiMaskLo, uHiMaskHi, hiMask)
            * (1.0 - gradeSmoothstep(uHiFadeLo, uHiFadeHi, hiMask));
  float shW = pow(max(0.0, 1.0 - shMask), uShMaskPower)
            * (1.0 - gradeSmoothstep(uShFadeLo, uShFadeHi, shMask));
  float hiStr = (highlights < 0.0) ? uHiStrengthNeg : uHiStrengthPos;
  float shStr = (shadows < 0.0) ? uShStrengthNeg : uShStrengthPos;
  // Negative highlights darken brights; positive shadows lift darks.
  float stops = hiW * highlights * hiStr + shW * shadows * shStr;
  return c * exp2(stops);
}

vec3 applyWhitesBlacks(vec3 c, float whites, float blacks) {
  if (abs(whites) < 1e-6 && abs(blacks) < 1e-6) return c;
  float y = dot(max(c, 0.0), kLuma);
  float x = y;
  if (abs(blacks) >= 1e-6) {
    float knee = pow(1.0 - gradeSmoothstep(0.0, uBlacksEnd, x), uBlacksMaskPower);
    float amount = (blacks < 0.0) ? uBlacksAmountNeg : uBlacksAmountPos;
    x *= exp2(blacks * amount * knee);
  }
  if (abs(whites) >= 1e-6) {
    float whW = gradeSmoothstep(uWhitesMaskLo, uWhitesMaskHi, x)
              * (1.0 - gradeSmoothstep(uWhitesFadeLo, uWhitesFadeHi, x));
    x *= exp2(whites * uWhitesAmount * whW);
  }
  x = max(x, 0.0);
  if (y < 1e-8) return c;
  return c * (x / y);
}

float hueDegrees(vec3 c) {
  float maxC = max(c.r, max(c.g, c.b));
  float minC = min(c.r, min(c.g, c.b));
  float d = maxC - minC;
  if (d < 1e-8) return 0.0;
  float h;
  if (maxC == c.r) h = mod((c.g - c.b) / d, 6.0);
  else if (maxC == c.g) h = (c.b - c.r) / d + 2.0;
  else h = (c.r - c.g) / d + 4.0;
  h *= 60.0;
  if (h < 0.0) h += 360.0;
  return h;
}

float chroma(vec3 c, float y) {
  vec3 d = c - vec3(y);
  return sqrt(dot(d, d));
}

vec3 applyVibranceSaturation(vec3 c, float vibrance, float saturation) {
  if (abs(vibrance) < 1e-6 && abs(saturation) < 1e-6) return c;
  float y = dot(max(c, 0.0), kLuma);
  vec3 outc = c;

  if (abs(vibrance) >= 1e-6) {
    float sat = chroma(outc, y);
    float fade = gradeSmoothstep(uVibChromaFadeLo, uVibChromaFadeHi, sat);
    float floor = vibrance < 0.0 ? uVibChromaFloorNeg : 0.0;
    float lowSatWeight = 1.0 - (1.0 - floor) * fade;
    float hue = hueDegrees(outc);
    float skinDist = min(abs(hue - uSkinHueCenter), 360.0 - abs(hue - uSkinHueCenter));
    float skin = 1.0 - gradeSmoothstep(0.0, uSkinHueWidth, skinDist);
    float skinScale = pow(uSkinVibranceScale, skin);
    float strength = vibrance >= 0.0 ? uVibranceAmountPos : uVibranceAmountNeg;
    float amount = vibrance * strength * lowSatWeight * skinScale;
    outc = vec3(y) + (outc - vec3(y)) * (1.0 + amount);
  }

  if (abs(saturation) >= 1e-6) {
    float strength = saturation >= 0.0 ? uSaturationAmountPos : uSaturationAmountNeg;
    float weight = 1.0;
    if (saturation > 0.0) {
      float sat = chroma(outc, y);
      weight = 1.0 - gradeSmoothstep(uSatChromaFadeLo, uSatChromaFadeHi, sat);
    }
    outc = vec3(y) + (outc - vec3(y)) * (1.0 + saturation * strength * weight);
  }
  return outc;
}

// Soft highlight shoulder, hue-preserving via max-channel scale.
vec3 softShoulder(vec3 c) {
  float m = max(c.r, max(c.g, c.b));
  if (m <= uShoulderKnee || m < 1e-8) return c;
  float over = m - uShoulderKnee;
  float m2 = uShoulderKnee + over / (1.0 + over / uShoulderRoom);
  return c * (m2 / m);
}

// Bayer 4×4 → −1…1
float bayerDither(vec2 frag) {
  int x = int(mod(floor(frag.x), 4.0));
  int y = int(mod(floor(frag.y), 4.0));
  // 4×4 Bayer matrix / 16 − 0.5, then *2 → −1…1
  int idx = y * 4 + x;
  float v = 0.0;
  if (idx == 0) v = 0.0;
  else if (idx == 1) v = 8.0;
  else if (idx == 2) v = 2.0;
  else if (idx == 3) v = 10.0;
  else if (idx == 4) v = 12.0;
  else if (idx == 5) v = 4.0;
  else if (idx == 6) v = 14.0;
  else if (idx == 7) v = 6.0;
  else if (idx == 8) v = 3.0;
  else if (idx == 9) v = 11.0;
  else if (idx == 10) v = 1.0;
  else if (idx == 11) v = 9.0;
  else if (idx == 12) v = 15.0;
  else if (idx == 13) v = 7.0;
  else if (idx == 14) v = 13.0;
  else v = 5.0;
  return (v / 16.0 - 0.5) * 2.0;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = (frag - vec2(uDestLeft, uDestTop)) / vec2(uDestWidth, uDestHeight);
  uv = vec2(uCropLeft, uCropTop) + uv * vec2(uCropWidth, uCropHeight);

  // Mask is sampled with the sampler's LINEAR filter (never nearest).
  float mask01 = 0.5;
  if (uHasMask > 0.5) {
    mask01 = unpackMask(texture(uMask, uv));
  }

  if (uDebugMask > 0.5) {
    fragColor = vec4(vec3(mask01), 1.0);
    return;
  }

  vec4 src = texture(uTex, uv);
  vec3 lin = vec3(srgbToLinear(src.r), srgbToLinear(src.g), srgbToLinear(src.b));

  lin = whiteBalance(lin, uTemperature, uTint);
  lin *= exp2(uExposure);
  lin = applyContrast(lin, uContrast);
  lin = applyLocalTone(lin, mask01, uHighlights, uShadows);
  lin = applyWhitesBlacks(lin, uWhites, uBlacks);
  lin = applyVibranceSaturation(lin, uVibrance, uSaturation);
  lin = softShoulder(lin);

  vec3 srgb = vec3(
    linearToSrgb(lin.r),
    linearToSrgb(lin.g),
    linearToSrgb(lin.b)
  );

  if (uDither > 0.5) {
    float d = bayerDither(frag) * uDitherAmp;
    srgb += vec3(d);
  }

  // Force opaque — Impeller JPEG samples can report a=0, which painted the
  // edit stage as a solid black frame over the black letterbox.
  fragColor = vec4(clamp(srgb, 0.0, 1.0), 1.0);
}
