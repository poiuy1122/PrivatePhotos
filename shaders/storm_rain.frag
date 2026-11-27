#version 460 core

// Four parallax layers of rain. Drawn over the bolt layer so rain stays in front.
// Output is premultiplied alpha.

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uFlash;
uniform float uDensity;
uniform float uWind;
uniform float uDark;
uniform float uSeed;

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21) + uSeed);
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  float aspect = uSize.x / max(uSize.y, 1.0);
  float t = uTime;
  float slant = (0.22 + uWind * 0.32) * aspect;
  vec2 p = vec2(uv.x + (uv.y - 0.35) * slant, uv.y);
  float density = clamp(uDensity, 0.0, 2.0);

  vec3 accum = vec3(0.0);
  float alpha = 0.0;

  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    float depth = fi / 3.0;

    float cols = mix(82.0, 24.0, depth);
    float rows = mix(25.0, 8.0, depth);
    float speed = mix(0.55, 2.15, depth);
    float thickness = mix(0.050, 0.115, depth);

    vec2 q = p;
    q.x *= cols;
    float colHash = hash21(vec2(floor(q.x), fi * 11.7 + 2.3));
    float colSpeed = 0.82 + 0.36 * hash21(vec2(floor(q.x), fi * 4.1 + 9.0));
    q.x += colHash * 0.70;
    q.y = q.y * rows - t * speed * rows * colSpeed + colHash * 7.0;

    vec2 cell = floor(q);
    vec2 f = fract(q);
    float h = hash21(cell + vec2(fi * 23.1, fi * 3.7));
    float h2 = hash21(cell + vec2(7.3, 9.1) + fi * 2.9);

    float dropX = 0.17 + 0.66 * h;
    float dx = abs(f.x - dropX);
    float streak = 1.0 - smoothstep(thickness * 0.25, thickness, dx);

    float dashLen = mix(0.20, 0.46, depth) * (0.84 + 0.30 * h2);
    float dashCenter = 0.5 + (h - 0.5) * 0.34;
    float distY = abs(f.y - dashCenter);
    float ymask = 1.0 - smoothstep(dashLen * 0.5, dashLen * 0.5 + 0.16, distY);

    // Heavier rain fills in more of the cells, weaker rain leaves gaps.
    float cut = 0.62 - 0.26 * density;
    float present = smoothstep(cut, cut + 0.10, h2);
    float drop = streak * ymask * present;

    float layerAlpha = mix(0.055, 0.285, depth) * density;
    layerAlpha *= mix(0.72, 1.0, uDark);
    float a = clamp(drop * layerAlpha, 0.0, 1.0);

    vec3 farColor = vec3(0.50, 0.60, 0.76);
    vec3 nearColor = vec3(0.82, 0.89, 1.0);
    vec3 rainColor = mix(farColor, nearColor, depth);
    rainColor = mix(vec3(0.20, 0.26, 0.35), rainColor, uDark);
    rainColor *= 0.85 + uFlash * 0.95;
    rainColor *= mix(vec3(1.0), vec3(0.90, 0.95, 1.08), depth);

    accum = rainColor * a + accum * (1.0 - a);
    alpha = a + alpha * (1.0 - a);
  }

  // A sparse foreground layer: a few very long, fast streaks close to the lens.
  // It gives the rain depth without the extra cost of another full grid pass.
  {
    vec2 q = p;
    q.x *= 18.0;
    float colH = hash21(vec2(floor(q.x), 61.0));
    q.x += colH * 0.6;
    q.y = q.y * 5.5 - t * 3.0 * 5.5 * (0.9 + 0.2 * colH) + colH * 4.0;
    vec2 cell = floor(q);
    vec2 f = fract(q);
    float h = hash21(cell + 93.1);
    float dropX = 0.24 + 0.52 * h;
    float dx = abs(f.x - dropX);
    float streak = 1.0 - smoothstep(0.035, 0.085, dx);
    float len = 0.22 + 0.30 * h;
    float ymask = 1.0 - smoothstep(len * 0.5, len * 0.5 + 0.10, abs(f.y - 0.5));
    float present = smoothstep(0.48, 0.62, hash21(cell + 13.1));
    float a = clamp(streak * ymask * present * 0.30 * density, 0.0, 1.0);
    vec3 c = mix(
      vec3(0.20, 0.26, 0.35),
      vec3(0.88, 0.94, 1.0),
      uDark
    );
    c *= 0.9 + uFlash * 1.1;
    accum = c * a + accum * (1.0 - a);
    alpha = a + alpha * (1.0 - a);
  }

  // The wet base under the rain: a full-screen sheet of water plus mist pooling
  // at the bottom edge, so the streaks read as if they sit in front of glass.
  // Ground haze: splash mist hugging the lower edge of the screen.
  float ground = smoothstep(0.52, 1.0, uv.y);
  vec3 hazeColor = mix(vec3(0.30, 0.36, 0.45), vec3(0.03, 0.05, 0.08), uDark);
  float hazeAlpha =
      ground * mix(0.030, 0.075, uDark) * (0.55 + 0.45 * density);

  // Wet veil: the whole pane is behind a thin layer of water, which cools the
  // colors down and lowers the contrast a touch.
  vec3 veilColor = mix(vec3(0.16, 0.20, 0.26), vec3(0.01, 0.015, 0.03), uDark);
  float veilAlpha = mix(0.014, 0.045, uDark);

  // Veil first, then the ground mist; both sit under the streaks (premultiplied).
  vec3 wet = veilColor * veilAlpha;
  float wetAlpha = veilAlpha;
  wet = hazeColor * hazeAlpha + wet * (1.0 - hazeAlpha);
  wetAlpha = hazeAlpha + wetAlpha * (1.0 - hazeAlpha);
  accum = wet + accum * (1.0 - wetAlpha);
  alpha = wetAlpha + alpha * (1.0 - wetAlpha);

  accum = clamp(accum, vec3(0.0), vec3(1.0));
  accum = min(accum, vec3(alpha));
  fragColor = vec4(accum, clamp(alpha, 0.0, 1.0));
}
