#version 460 core
precision highp float;
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uExposure;
uniform float uContrast;
uniform float uHighlights;
uniform float uShadows;
uniform float uWhites;
uniform float uBlacks;
uniform float uTemp;
uniform float uTint;
uniform float uVibrance;
uniform float uSaturation;
uniform float uTexture;
uniform float uClarity;
uniform float uDehaze;
uniform float uVigAmt;
uniform float uVigMid;
uniform float uVigRound;
uniform float uVigFeather;
uniform float uGrain;
uniform float uGrainSize;
uniform float uSharp;
uniform float uNR;
uniform float uDistort;
uniform float uLensVig;
uniform float uBW;
uniform vec3 uGradeS;
uniform vec3 uGradeM;
uniform vec3 uGradeH;
uniform float uBlend;
uniform float uBalance;
uniform vec3 uH0;
uniform vec3 uH1;
uniform vec3 uH2;
uniform vec3 uH3;
uniform vec3 uH4;
uniform vec3 uH5;
uniform vec3 uH6;
uniform vec3 uH7;
uniform float uMaskType;
uniform vec2 uMaskPos;
uniform float uMaskAngle;
uniform float uMaskSize;
uniform float uMaskFeather;
uniform float uMaskInvert;
uniform float uMExp;
uniform float uMContrast;
uniform float uMSat;
uniform float uMTemp;
uniform float uMShadows;
uniform float uMHighlights;
uniform float uSpotCount;
uniform vec3 uSpot0;
uniform vec3 uSpot1;
uniform vec3 uSpot2;
uniform vec3 uSpot3;
uniform vec3 uSpot4;
uniform vec3 uSpot5;
uniform float uCurveOn;
uniform sampler2D uTex;
uniform sampler2D uCurve;

out vec4 fragColor;

const vec3 LW = vec3(0.2126, 0.7152, 0.0722);

float lumaOf(vec3 c) { return dot(c, LW); }

vec3 rgb2hsv(vec3 c) {
  vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
  vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
  vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
  float d = q.x - min(q.w, q.y);
  float e = 1.0e-10;
  return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 hsv2rgb(vec3 c) {
  vec4 K = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
  vec3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
  return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
}

vec3 toLin(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }
vec3 toGam(vec3 c) { return pow(max(c, vec3(0.0)), vec3(1.0 / 2.2)); }

vec2 applySpot(vec2 uv, vec3 s, float aspect, float idx) {
  if (uSpotCount <= idx) return uv;
  vec2 d = (uv - s.xy) * vec2(aspect, 1.0);
  float dist = length(d) / max(s.z, 0.001);
  float w = 1.0 - smoothstep(0.65, 1.0, dist);
  vec2 off = vec2(2.3 * s.z / aspect, 0.0);
  if (s.x + off.x > 0.97) off = vec2(-2.3 * s.z / aspect, 0.0);
  return mix(uv, uv + off, w);
}

float hueBand(float h, float center) {
  float d = abs(h - center);
  d = min(d, 1.0 - d);
  return max(0.0, cos(1.5707963 * min(d / 0.125, 1.0)));
}

vec3 sampleAt(vec2 uv) { return texture(uTex, uv).rgb; }

vec3 blur9(vec2 uv, vec2 st) {
  vec3 c = sampleAt(uv) * 0.25;
  c += (sampleAt(uv + vec2(st.x, 0.0)) + sampleAt(uv - vec2(st.x, 0.0)) +
        sampleAt(uv + vec2(0.0, st.y)) + sampleAt(uv - vec2(0.0, st.y))) * 0.125;
  c += (sampleAt(uv + st) + sampleAt(uv - st) +
        sampleAt(uv + vec2(st.x, -st.y)) + sampleAt(uv + vec2(-st.x, st.y))) * 0.0625;
  return c;
}

vec3 tonal(vec3 c, float hi, float sh, float wh, float bl) {
  float L = lumaOf(c);
  float stops = sh * (1.0 - smoothstep(0.0, 0.5, L)) + hi * smoothstep(0.5, 1.0, L)
              + bl * 0.5 * (1.0 - smoothstep(0.0, 0.25, L)) + wh * 0.5 * smoothstep(0.75, 1.0, L);
  return c * exp2(stops);
}

vec3 contrastS(vec3 c, float k) {
  // k in -1..1
  vec3 lin = (c - 0.5) * (1.0 + k) + 0.5;
  vec3 s = c + (c - c * c) * 0.0;
  vec3 curve = c * c * (3.0 - 2.0 * c);
  vec3 sc = mix(c, curve, clamp(k, 0.0, 1.0));
  return k >= 0.0 ? sc : lin;
}

vec3 hslAdj(vec3 c, vec3 h0, vec3 h1, vec3 h2, vec3 h3, vec3 h4, vec3 h5, vec3 h6, vec3 h7) {
  vec3 hsv = rgb2hsv(clamp(c, 0.0, 1.0));
  float h = hsv.x;
  float w0 = hueBand(h, 0.0);
  float w1 = hueBand(h, 30.0 / 360.0);
  float w2 = hueBand(h, 60.0 / 360.0);
  float w3 = hueBand(h, 120.0 / 360.0);
  float w4 = hueBand(h, 180.0 / 360.0);
  float w5 = hueBand(h, 240.0 / 360.0);
  float w6 = hueBand(h, 280.0 / 360.0);
  float w7 = hueBand(h, 320.0 / 360.0);
  w0 = max(w0, hueBand(h, 1.0));
  vec3 a = h0 * w0 + h1 * w1 + h2 * w2 + h3 * w3 + h4 * w4 + h5 * w5 + h6 * w6 + h7 * w7;
  hsv.x = fract(hsv.x + a.x * (30.0 / 360.0) / 100.0 + 1.0);
  hsv.y = clamp(hsv.y * (1.0 + a.y / 100.0), 0.0, 1.0);
  hsv.z = clamp(hsv.z * exp2(a.z / 100.0 * 0.6), 0.0, 1.5);
  return hsv2rgb(hsv);
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  vec2 uv = fc / uSize;
  float aspect = uSize.x / uSize.y;

  // healing spots
  uv = applySpot(uv, uSpot0, aspect, 0.0);
  uv = applySpot(uv, uSpot1, aspect, 1.0);
  uv = applySpot(uv, uSpot2, aspect, 2.0);
  uv = applySpot(uv, uSpot3, aspect, 3.0);
  uv = applySpot(uv, uSpot4, aspect, 4.0);
  uv = applySpot(uv, uSpot5, aspect, 5.0);

  // lens distortion
  vec2 cen = uv - 0.5;
  float r2 = dot(cen * vec2(aspect, 1.0), cen * vec2(aspect, 1.0));
  vec2 suv = uv;
  if (abs(uDistort) > 0.001) {
    suv = 0.5 + cen * (1.0 + uDistort / 100.0 * 0.25 * r2);
  }
  suv = clamp(suv, 0.0, 1.0);

  float longEdge = max(uSize.x, uSize.y);
  vec2 px = vec2(1.0) / uSize * (longEdge / 1000.0);

  vec3 base = sampleAt(suv);
  vec3 c = base;

  // noise reduction
  if (uNR > 0.5) {
    vec3 b = blur9(suv, px * 1.6);
    c = mix(c, b, clamp(uNR / 100.0, 0.0, 1.0) * 0.85);
  }

  // detail layers from the (noise reduced) sample
  vec3 detail = vec3(0.0);
  if (abs(uTexture) > 0.5 || uSharp > 0.5) {
    vec3 b = blur9(suv, px * 1.5);
    detail += (c - b) * (uTexture / 100.0 * 1.6 + uSharp / 150.0 * 1.4);
  }
  if (abs(uClarity) > 0.5) {
    vec3 b = blur9(suv, px * 9.0);
    float L0 = lumaOf(c);
    detail += (c - b) * (uClarity / 100.0 * 1.4) * (1.0 - abs(2.0 * L0 - 1.0));
  }

  // white balance (gamma space gains)
  float t = uTemp / 100.0;
  float tn = uTint / 100.0;
  vec3 g = vec3((1.0 + 0.25 * t) * (1.0 + 0.1 * tn), 1.0 - 0.2 * tn, (1.0 - 0.25 * t) * (1.0 + 0.1 * tn));
  g /= dot(g, LW);
  c *= g;

  // exposure in linear light
  vec3 lin = toLin(c) * exp2(uExposure);
  c = toGam(lin);

  // tonal
  c = tonal(c, uHighlights / 100.0, uShadows / 100.0, uWhites / 100.0, uBlacks / 100.0);
  c = clamp(c, 0.0, 1.0);

  // contrast
  c = contrastS(c, uContrast / 100.0);
  c = clamp(c, 0.0, 1.0);

  // tone curve (master)
  if (uCurveOn > 0.5) {
    c = vec3(
      texture(uCurve, vec2(c.r * 0.99609375 + 0.001953125, 0.5)).r,
      texture(uCurve, vec2(c.g * 0.99609375 + 0.001953125, 0.5)).r,
      texture(uCurve, vec2(c.b * 0.99609375 + 0.001953125, 0.5)).r);
  }

  // HSL
  c = hslAdj(c, uH0, uH1, uH2, uH3, uH4, uH5, uH6, uH7);

  // vibrance and saturation
  float L = lumaOf(c);
  float mx = max(c.r, max(c.g, c.b));
  float mn = min(c.r, min(c.g, c.b));
  float sat = (mx - mn) / max(mx, 0.0001);
  vec3 hv = rgb2hsv(c);
  float skin = hueBand(hv.x, 28.0 / 360.0);
  float sv = 1.0 + (uVibrance / 100.0) * (1.0 - sat) * (1.0 - 0.45 * skin);
  c = L + (c - L) * sv;
  float ss = 1.0 + uSaturation / 100.0;
  L = lumaOf(c);
  c = L + (c - L) * ss;
  c = clamp(c, 0.0, 1.0);

  // color grading
  if (uGradeS.y + uGradeM.y + uGradeH.y > 0.5 || abs(uGradeS.z) + abs(uGradeM.z) + abs(uGradeH.z) > 0.5) {
    float Lg = lumaOf(c);
    float bal = uBalance / 100.0;
    float lg = clamp(Lg - bal * 0.25, 0.0, 1.0);
    float bw = mix(1.2, 3.0, 1.0 - uBlend / 100.0);
    float ws = pow(1.0 - lg, bw);
    float wh = pow(lg, bw);
    float wm = max(0.0, 1.0 - ws - wh) + 0.2 * (1.0 - abs(2.0 * lg - 1.0));
    vec3 ts = (hsv2rgb(vec3(uGradeS.x / 360.0, 1.0, 1.0)) - 0.5) * (uGradeS.y / 100.0);
    vec3 tm = (hsv2rgb(vec3(uGradeM.x / 360.0, 1.0, 1.0)) - 0.5) * (uGradeM.y / 100.0);
    vec3 th = (hsv2rgb(vec3(uGradeH.x / 360.0, 1.0, 1.0)) - 0.5) * (uGradeH.y / 100.0);
    c += (ts * ws + tm * wm + th * wh) * 0.35;
    c += (uGradeS.z * ws + uGradeM.z * wm + uGradeH.z * wh) / 100.0 * 0.25;
    c = clamp(c, 0.0, 1.0);
  }

  // add detail
  c += detail;

  // dehaze (cheap global version)
  if (abs(uDehaze) > 0.5) {
    float d = uDehaze / 100.0;
    float Ld = lumaOf(c);
    c = (c - vec3(0.06 * d)) * (1.0 + 0.35 * d);
    c = Ld + (c - Ld) * (1.0 + 0.2 * d);
  }
  c = clamp(c, 0.0, 1.0);

  // local mask
  if (uMaskType > 0.5) {
    vec2 q = (uv - uMaskPos) * vec2(aspect, 1.0);
    float m = 0.0;
    float a = radians(uMaskAngle);
    float f = max(uMaskFeather / 100.0, 0.02);
    if (uMaskType < 1.5) {
      vec2 dir = vec2(cos(a), sin(a));
      float d = dot(q, dir);
      m = smoothstep(-f * 0.6, f * 0.6, -d);
    } else {
      vec2 rq = vec2(cos(a) * q.x + sin(a) * q.y, -sin(a) * q.x + cos(a) * q.y);
      float rad = max(uMaskSize / 100.0, 0.02);
      float d = length(rq / vec2(rad * 1.3, rad)) ;
      m = 1.0 - smoothstep(1.0 - f, 1.0 + f * 0.3, d);
    }
    if (uMaskInvert > 0.5) m = 1.0 - m;
    vec3 lc = c;
    lc = toGam(toLin(lc) * exp2(uMExp));
    lc = tonal(lc, uMHighlights / 100.0, uMShadows / 100.0, 0.0, 0.0);
    lc = contrastS(clamp(lc, 0.0, 1.0), uMContrast / 100.0);
    float Lm = lumaOf(lc);
    lc = Lm + (lc - Lm) * (1.0 + uMSat / 100.0);
    float tm2 = uMTemp / 100.0;
    vec3 gm = vec3(1.0 + 0.25 * tm2, 1.0, 1.0 - 0.25 * tm2);
    lc *= gm / dot(gm, LW);
    c = mix(c, clamp(lc, 0.0, 1.0), m);
  }

  // vignette
  if (abs(uVigAmt) > 0.5 || uLensVig > 0.5) {
    vec2 vq = (uv - 0.5) * vec2(mix(1.0, aspect, 0.5 + uVigRound / 200.0), 1.0);
    float dd = length(vq) / 0.7071;
    float mid = uVigMid / 100.0 * 0.8;
    float fth = max(uVigFeather / 100.0, 0.05);
    float vm = smoothstep(mid, mid + fth * 0.9 + 0.1, dd);
    c *= 1.0 + (uVigAmt / 100.0) * vm * (uVigAmt < 0.0 ? 0.9 : 1.2);
    c *= 1.0 + uLensVig * 0.08 * dd * dd;
  }

  // black and white
  if (uBW > 0.5) {
    float Lb = lumaOf(c);
    c = vec3(Lb);
  }

  // grain
  if (uGrain > 0.5) {
    vec2 gp = floor(fc / max(1.0, uGrainSize / 25.0 * (longEdge / 1000.0) * 1.2));
    float n = fract(sin(dot(gp, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
    float Lg2 = lumaOf(c);
    c += n * (uGrain / 100.0) * 0.28 * (1.0 - abs(2.0 * Lg2 - 1.0) * 0.6);
  }

  fragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}
