#version 460 core

// Liquid-glass edge refraction for BackdropFilter + ImageFilter.shader.
//
// The engine feeds this shader in two steps:
//   1. the first `vec2` uniform is set to the size of the input texture;
//   2. the first `sampler2D` uniform is bound to that texture.
// Every float uniform after the vec2 (starting at index 2) is ours.
//
// BackdropFilter input coordinates are **global to the screen**, and the
// texture is already in screen orientation (top-left origin) as of Flutter
// 3.47. The panel's global rect is passed in as normalized screen UV;
// otherwise the "edges" would be the edges of the display instead of the
// edges of the glass.
//
// The model is a thick glass slab with a rounded-rect bevel: the closer a
// pixel is to the panel boundary, the more its sample point moves inward
// along the boundary normal. The normal is taken from a rounded-rect SDF so
// corners bend light diagonally instead of being sheared along an axis.
// R/G/B use slightly different offsets for a thin chromatic fringe.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;           // set by the engine: backdrop texture size
uniform sampler2D uTexture;   // set by the engine: backdrop texture

uniform vec2 uPanelOrigin;    // panel top-left, normalized to screen size
uniform vec2 uPanelSize;      // panel size, normalized to screen size
uniform float uEdgeRatio;     // edge refraction band width / panel width
uniform float uStrengthRatio; // max sample offset / panel width
uniform float uChroma;        // channel separation (0 = none)
uniform float uZoom;          // slight center magnification
uniform float uRadiusRatio;   // corner radius / panel width
uniform float uMirror;        // reflection of the content above (0 = off)
uniform float uMirrorFade;    // reflection fade-out distance / panel height

out vec4 fragColor;

void main() {
  // 全局屏幕 UV。
  //
  // 注意：这里**不能**再给 GLES 做 y 翻转。Flutter 3.47 的 ImageFilter
  // 会把背景纹理按屏幕方向（左上为原点）交给着色器；旧版文档里
  // 「GLES 需要手动翻转」的说明只适用于直接采样纹理的 SpriteShader。
  // 实测（Medium Phone API 37 / Impeller GLES）：再加一次翻转会让整块
  // 面板采到上下颠倒的背景，边缘也按镜像后的矩形计算，看起来像
  // 「没有折射、只有错位的模糊」。
  vec2 uv = FlutterFragCoord().xy / uSize;

  vec2 panelSizePx = uPanelSize * uSize;
  vec2 halfSize = panelSizePx * 0.5;
  // 相对面板中心的位置（纹理像素）。
  vec2 p = (uv - uPanelOrigin) * uSize - halfSize;

  // 圆角矩形 SDF：负值在内部，绝对值是到边界的距离。
  // 半径不超过短边的一半，薄栏传入大半径时也不会把整块压扁。
  float radius = clamp(
      uRadiusRatio * panelSizePx.x, 0.0, min(halfSize.x, halfSize.y));
  vec2 q = abs(p) - (halfSize - vec2(radius));
  float sdf = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
  float inside = -sdf;

  float bevel = max(uEdgeRatio * panelSizePx.x, 1.0);
  // 薄栏（标题栏 56px、导航 54px）如果按 60px 的带算，整块都成了「边缘」，
  // 背景会被整体压扁而不是只在四边弯曲。把带压到短边 45% 内，
  // 中间至少留 10% 的平直区，边缘才会有清晰的透镜弧。
  bevel = min(bevel, min(panelSizePx.x, panelSizePx.y) * 0.45);
  float edge = 1.0 - smoothstep(0.0, bevel, inside);
  edge *= edge; // stronger right at the rim

  // 向内法线：圆角段沿角点方向，直边段沿最近的一条边。
  // 只认四条直边的话，圆角附近的采样会沿单一轴滑动，看起来像被斜着
  // 扯开而不是被透镜压弯。
  vec2 inward;
  if (q.x > 0.0 && q.y > 0.0) {
    inward = -sign(p) * normalize(q);
  } else if (q.x > q.y) {
    inward = vec2(p.x > 0.0 ? -1.0 : 1.0, 0.0);
  } else {
    inward = vec2(0.0, p.y > 0.0 ? -1.0 : 1.0);
  }

  float strength = uStrengthRatio * panelSizePx.x;
  vec2 offset = inward * (strength * edge);

  // Tiny center magnification around the panel center, not the screen center.
  vec2 panelCenter = uPanelOrigin + uPanelSize * 0.5;
  vec2 zoomUv = panelCenter + (uv - panelCenter) * (1.0 - uZoom);

  vec2 uvG = clamp(zoomUv + offset / uSize, 0.0, 1.0);
  vec2 uvR = clamp(zoomUv + offset * (1.0 + uChroma) / uSize, 0.0, 1.0);
  vec2 uvB = clamp(zoomUv + offset * (1.0 - uChroma) / uSize, 0.0, 1.0);

  vec4 base = texture(uTexture, uvG);
  vec3 refracted = vec3(
    texture(uTexture, uvR).r,
    base.g,
    texture(uTexture, uvB).b
  );

  // 上方反射：把面板顶边当成镜面，向下逐行采样顶边之上的背景。
  //
  // 底部导航常悬在列表留白上，背后可能什么都没有；真正好看的是它把
  // 上方正在滚动的照片映进胶囊里。这里只对「顶边以上」做一次垂直镜像，
  // 越靠近面板底部采样点越高、混合越淡，看起来像玻璃表面把上方的画
  // 折进自身，而不是贴了一张半透明截图。
  if (uMirror > 0.0) {
    float panelTopPx = uPanelOrigin.y * uSize.y;
    float depth = max(FlutterFragCoord().y - panelTopPx, 0.0);
    float fadeHeight = max(panelSizePx.y * uMirrorFade, 1.0);
    float fade = 1.0 - smoothstep(0.0, fadeHeight, depth);

    vec2 mirrorUv = uv;
    // 镜面在顶边：depth 越深，采样点越往上（镜像）。
    mirrorUv.y = clamp((panelTopPx - depth) / uSize.y, 0.0, 1.0);
    // 一点点横向错位：纯垂直镜像太像复制粘贴，微斜更像曲面玻璃的倒影。
    mirrorUv.x = clamp(
        mirrorUv.x + (depth / max(panelSizePx.y, 1.0)) * uMirror * 0.02,
        0.0, 1.0);

    // 镜面本身带一点玻璃染色，反射不会比正面的背景更亮。
    vec3 mirrorColor = texture(uTexture, mirrorUv).rgb;
    refracted = mix(refracted, mirrorColor, clamp(uMirror * fade, 0.0, 1.0));
  }

  // The backdrop is opaque (aurora + photos); keep its alpha for correctness.
  fragColor = vec4(refracted, base.a);
}
