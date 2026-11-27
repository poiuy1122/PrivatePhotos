#version 460 core

// Storm backdrop for the atmosphere overlay: a faint storm veil, low air haze
// at the bottom and a soft vignette.
//
// Deliberately static — it has no uTime uniform. The old version rendered a
// drifting fbm cloud deck, which on the light theme looked like grey smudges
// crawling across the UI, so the sky is now a still layer.
// Output is premultiplied alpha so it can be layered on top of the gallery UI.

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uDensity;
uniform float uDark;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  float aspect = uSize.x / max(uSize.y, 1.0);
  float density = clamp(uDensity, 0.0, 2.0);

  // Faint storm veil behind everything: a cool cast rather than shapes.
  vec3 veilColor = mix(vec3(0.14, 0.17, 0.22), vec3(0.006, 0.010, 0.020), uDark);
  float veilAlpha = mix(0.010, 0.055, uDark);

  // Low air haze at the bottom of the screen, stronger as the rain gets heavier.
  float haze = smoothstep(0.40, 1.0, uv.y);
  vec3 hazeColor = mix(vec3(0.28, 0.33, 0.40), vec3(0.035, 0.052, 0.085), uDark);
  float hazeAlpha = haze * mix(0.022, 0.060, uDark) * (0.55 + 0.45 * density);

  // Soft cinematic vignette.
  vec2 v = (uv - 0.5) * vec2(aspect, 1.0);
  float vignette = smoothstep(0.42, 1.12, length(v));
  vec3 vignetteColor = vec3(0.0, 0.008, 0.025);
  float vignetteAlpha = vignette * mix(0.025, 0.095, uDark);

  vec3 outColor = veilColor * veilAlpha;
  float outAlpha = veilAlpha;
  outColor = hazeColor * hazeAlpha + outColor * (1.0 - hazeAlpha);
  outAlpha = hazeAlpha + outAlpha * (1.0 - hazeAlpha);
  outColor += vignetteColor * vignetteAlpha * (1.0 - outAlpha);
  outAlpha += vignetteAlpha * (1.0 - outAlpha);

  outColor = clamp(outColor, vec3(0.0), vec3(1.0));
  outColor = min(outColor, vec3(outAlpha));
  fragColor = vec4(outColor, clamp(outAlpha, 0.0, 1.0));
}
