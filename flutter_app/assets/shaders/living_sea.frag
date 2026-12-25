// LivingSea — Btmus 4.0 design engine (architecture §2.1).
//
// Domain-warped fbm value noise: 3-4 pale, desaturated liquid currents
// drifting over a deep dark base (#0A0A09 / #141413), soft vignette,
// fine static grain. Colours arrive as uniforms from the dominants
// table (Ahmed's recipe: 52% dominant, 25% fixed ivory/neutral/
// grey-brown never changing, 18% other palette, 5% crimson current); the shader additionally
// desaturates and caps luminance so the sea can never become bright
// paper (the v1 look Ahmed rejected).
//
// Uniform order is the Dart setFloat index order in living_sea.dart:
//   0     uTime       seconds of drift
//   1..2  uResolution logical pixels
//   3..6  uDominantA  outgoing dominant (RGBA, 0..1)
//   7..10 uDominantB  incoming dominant (RGBA, 0..1)
//   11..14 uAccent    accent, already lerped in Dart (RGBA, 0..1)
//   15    uMorphT     eased morph progress 0..1 (650ms easeInOutCubic)

#include <flutter/runtime_effect.glsl>

uniform float uTime;
uniform vec2 uResolution;
uniform vec4 uDominantA;
uniform vec4 uDominantB;
uniform vec4 uAccent;
uniform float uMorphT;

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float valueNoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = hash(i);
  float b = hash(i + vec2(1.0, 0.0));
  float c = hash(i + vec2(0.0, 1.0));
  float d = hash(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// 4-octave fbm with a rotation between octaves to hide axis alignment.
float fbm(vec2 p) {
  float value = 0.0;
  float amplitude = 0.5;
  mat2 rot = mat2(0.80, 0.60, -0.60, 0.80);
  for (int i = 0; i < 4; i++) {
    value += amplitude * valueNoise(p);
    p = rot * p * 2.02 + vec2(11.3, 7.1);
    amplitude *= 0.5;
  }
  return value;
}

// Pull a colour toward its own luminance: pale and desaturated, soft.
vec3 soften(vec3 colour, float saturation) {
  float lum = dot(colour, vec3(0.2126, 0.7152, 0.0722));
  return mix(vec3(lum), colour, saturation);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = fragCoord / uResolution;
  float aspect = uResolution.x / uResolution.y;
  vec2 p = (uv - 0.5) * vec2(aspect, 1.0) * 2.4;

  float t = uTime * 0.045;

  // Domain warp: two fbm fields bend the sampling space, a third field
  // sampled through the warp becomes the visible currents.
  vec2 q = vec2(
    fbm(p + vec2(0.0, 0.0) + t * 0.7),
    fbm(p + vec2(5.2, 1.3) - t * 0.5)
  );
  vec2 r = vec2(
    fbm(p + 2.2 * q + vec2(1.7, 9.2) + t),
    fbm(p + 2.2 * q + vec2(8.3, 2.8) - t * 0.8)
  );
  float f = fbm(p + 2.4 * r);
  // Independent field for the 18% other-palette wisps.
  float g = fbm(p * 1.35 - 2.0 * r + vec2(-t * 0.6, t * 0.4));

  // Morph: old dominant diminishes as the new one becomes, no dip
  // to black, no cut (architecture §2.2).
  vec3 dominant = soften(mix(uDominantA.rgb, uDominantB.rgb, uMorphT), 0.82);
  vec3 accent = soften(uAccent.rgb, 0.80);

  vec3 deep = dominant * 0.30;
  // Pale crest colour, luminance-capped: never bright paper.
  vec3 pale = min(mix(dominant, vec3(0.92, 0.90, 0.86), 0.22), vec3(0.78));
  vec3 accentPale = min(mix(accent, vec3(0.92, 0.90, 0.86), 0.18), vec3(0.74));

  // Deep base, faintly lifted toward the top like design v2.
  vec3 base = mix(
    vec3(0.039, 0.039, 0.035), // #0A0A09
    vec3(0.078, 0.078, 0.075), // #141413
    smoothstep(1.0, 0.0, uv.y) * 0.7
  );

  float current = smoothstep(0.32, 0.78, f);
  float crest = smoothstep(0.62, 0.92, f);
  float accentField = smoothstep(0.58, 0.95, g);

  // Fixed 25%: ivory / neutral / grey-brown, identical on every page
  // (no morph term), pale soft liquids at low strength over dark base.
  vec3 fixedIvory = vec3(0.980, 0.976, 0.961);   // #FAF9F5
  vec3 fixedNeutral = vec3(0.898, 0.882, 0.839); // #E5E1D6
  vec3 fixedGreyBrown = vec3(0.620, 0.588, 0.533); // #9E9688
  float fixedField = smoothstep(0.45, 0.90, fbm(p * 0.8 + vec2(3.1, 6.7)));
  vec3 fixedLiquid = mix(fixedGreyBrown, fixedNeutral, fixedField);
  fixedLiquid = mix(fixedLiquid, fixedIvory, crest * 0.5);

  vec3 colour = base;
  colour = mix(colour, fixedLiquid * 0.55, fixedField * 0.25); // fixed 25%
  colour = mix(colour, deep, current * 0.62);        // 52% dominant body
  colour = mix(colour, pale, crest * 0.42);          // pale liquid crests
  colour = mix(colour, accentPale, accentField * 0.18); // 18% other palette
  // 5% crimson current (#8B192E, SeaRecipe.crimsonAccent): visible red
  // accent field. Nintendo Red remains unconfirmed and is never guessed.
  float redField = smoothstep(0.87, 0.98, g);
  colour = mix(colour, vec3(0.545, 0.098, 0.180), redField * 0.72);
  colour += pale * pow(crest, 3.0) * 0.10;           // soft crest glow

  // Soft vignette.
  float vignette = 1.0 - 0.45 * smoothstep(0.55, 1.30, length(p * vec2(0.75, 1.0)));
  colour *= vignette;

  // Fine static grain (no time term: it must not flicker).
  colour += (hash(fragCoord) - 0.5) * 0.018;

  fragColor = vec4(colour, 1.0);
}
