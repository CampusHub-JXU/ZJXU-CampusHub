#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform sampler2D u_texture;
uniform float u_time;
uniform float u_intensity;
uniform float u_theme_r;
uniform float u_theme_g;
uniform float u_theme_b;
uniform float u_opacity;
uniform float u_monet_0_r;
uniform float u_monet_0_g;
uniform float u_monet_0_b;
uniform float u_monet_1_r;
uniform float u_monet_1_g;
uniform float u_monet_1_b;
uniform float u_monet_2_r;
uniform float u_monet_2_g;
uniform float u_monet_2_b;
uniform float u_complement_0_r;
uniform float u_complement_0_g;
uniform float u_complement_0_b;
uniform float u_complement_1_r;
uniform float u_complement_1_g;
uniform float u_complement_1_b;
uniform float u_complement_2_r;
uniform float u_complement_2_g;
uniform float u_complement_2_b;
uniform float u_is_dark_mode;
uniform float u_style;

out vec4 frag_color;

// 液态渐变（Apple 动态壁纸质感）：
// 低频正弦场反复扭曲坐标，得到大块、边缘顺滑、互相卷入的流动（不叠高频噪声，
// 所以不会像烟雾那样发散成一缕一缕）；再用扭曲后的相位做柔和的褶皱明暗，
// 另混入随噪声流动的白 / 黑色团，不加高光 / 亮片。配色仍取 Monet 主色 + 互补色。

vec3 saturate_color(vec3 color, float saturation) {
  float gray = dot(color, vec3(0.299, 0.587, 0.114));
  return mix(vec3(gray), color, saturation);
}

vec4 random4(vec2 i) {
  vec4 d = vec4(
    dot(i, vec2(12.9898, 78.233)),
    dot(i + vec2(1.0, 0.0), vec2(12.9898, 78.233)),
    dot(i + vec2(0.0, 1.0), vec2(12.9898, 78.233)),
    dot(i + vec2(1.0, 1.0), vec2(12.9898, 78.233))
  );
  return fract(sin(d) * 43758.5453123);
}

float noise(vec2 st) {
  vec2 i = floor(st);
  vec2 f = fract(st);
  vec4 h = random4(i);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(h.x, h.y, u.x) + (h.z - h.x) * u.y * (1.0 - u.x) + (h.w - h.y) * u.x * u.y;
}

// 只取两层低频噪声，给流动加一点不规则，避免纯正弦场的周期感。
float soft_noise(vec2 p) {
  return noise(p) * 0.65 + noise(p * 1.9 + vec2(3.1, 1.7)) * 0.35;
}

vec3 gradient_color(float t, vec3 c0, vec3 c1, vec3 c2) {
  float first_half = 1.0 - smoothstep(0.35, 0.58, t);
  vec3 lower = mix(c0, c1, smoothstep(0.04, 0.58, t));
  vec3 upper = mix(c1, c2, smoothstep(0.42, 0.96, t));
  return mix(upper, lower, first_half);
}

void main() {
  vec2 frag_coord = FlutterFragCoord().xy;
  vec2 uv = frag_coord / u_size;
  float intensity = clamp(u_intensity, 0.0, 1.0);
  float light_mode = 1.0 - step(0.5, u_is_dark_mode);
  float time = u_time * mix(0.55, 1.0, intensity);

  vec3 theme = vec3(u_theme_r, u_theme_g, u_theme_b);
  // Soft and ripple skip the multi-octave fluid warp entirely.
  if (u_style > 0.5) {
    vec3 base = mix(vec3(0.045, 0.05, 0.075), vec3(0.985, 0.987, 1.0), light_mode);
    vec3 tint = mix(theme, vec3(1.0), 0.22 * (1.0 - light_mode));
    vec3 accent = mix(tint, tint.brg, 0.48);
    vec2 aspect = u_size / min(u_size.x, u_size.y);
    vec3 color;
    if (u_style < 1.5) {
      vec2 a = (uv - vec2(0.17 + 0.16*sin(time*0.18), 0.06 + 0.09*cos(time*0.23))) * aspect;
      vec2 b = (uv - vec2(0.88 + 0.10*cos(time*0.21), 0.27 + 0.12*sin(time*0.19))) * aspect;
      float bloom = (0.23 + intensity*0.18);
      color = mix(base, tint, bloom * exp(-3.4 * dot(a,a)));
      color = mix(color, accent, bloom * exp(-4.0 * dot(b,b)));
    } else {
      vec2 p = (uv - vec2(0.84, 0.21)) * aspect;
      float radius = length(p);
      float wave = 32.0*radius - time*1.15 + 0.65*sin(p.x*9.0+time*0.55);
      float crest = 0.5 + 0.5*cos(wave);
      float fade = 1.0 - smoothstep(0.08, 1.05, radius);
      color = mix(base, tint, (0.18 + 0.32*intensity) * fade);
      color = mix(color, accent, 0.23 * fade * (1.0-crest));
      color = mix(color, vec3(1.0), crest*crest*crest * fade * mix(0.17,0.55,light_mode));
    }
    frag_color = vec4(color,1.0) * u_opacity;
  } else {
    vec2 q = (frag_coord - 0.5 * u_size) / min(u_size.x, u_size.y) * 2.2;

    // 液态扭曲：每层频率递增、幅度按 fi^1.45 衰减（高层压得更狠，弧线不出尖角），相位随时间缓慢漂移。
    float warp = mix(0.50, 0.92, intensity);
    for (int i = 1; i < 6; i++) {
      float fi = float(i);
      q += (warp / pow(fi, 1.45)) * vec2(
        sin(fi * 0.90 * q.y + time * (0.19 + 0.045 * fi) + fi * 1.3),
        cos(fi * 0.80 * q.x - time * (0.16 + 0.040 * fi) + fi * 2.1)
      );
    }

    float n = soft_noise(q * 0.55 + vec2(time * 0.04, -time * 0.03));

    // 主褶皱与次褶皱：方向略错开，叠出丝绸的交叠层次。
    float phase = q.x * 1.25 + q.y * 0.95 + n * 1.1;
    float fold = 0.5 + 0.5 * sin(phase);
    float phase2 = q.y * 1.55 - q.x * 0.55 + n * 0.9 + 1.3;
    float fold2 = 0.5 + 0.5 * sin(phase2);


    vec3 light_tint = mix(vec3(0.78, 0.88, 1.0), theme, 0.34);
    vec3 c0 = mix(vec3(u_monet_0_r, u_monet_0_g, u_monet_0_b), light_tint, 0.08 * light_mode);
    vec3 c1 = mix(vec3(u_monet_1_r, u_monet_1_g, u_monet_1_b), light_tint, 0.08 * light_mode);
    vec3 c2 = mix(vec3(u_monet_2_r, u_monet_2_g, u_monet_2_b), light_tint, 0.08 * light_mode);
    vec3 k0 = mix(vec3(u_complement_0_r, u_complement_0_g, u_complement_0_b), light_tint, 0.14 * light_mode);
    vec3 k1 = mix(vec3(u_complement_1_r, u_complement_1_g, u_complement_1_b), light_tint, 0.14 * light_mode);
    vec3 k2 = mix(vec3(u_complement_2_r, u_complement_2_g, u_complement_2_b), light_tint, 0.14 * light_mode);

    float t = clamp(mix(uv.y, fold, 0.55) + (fold2 - 0.5) * 0.25, 0.0, 1.0);
    vec3 color = gradient_color(t, c0, c1, c2);

    // 互补色只在次褶皱的鼓起处渗入，像另一股液体卷进来。
    vec3 accent = gradient_color(fold2, k0, k1, k2);
    float accent_mix = smoothstep(0.55, 1.0, fold2) * smoothstep(0.15, 0.85, n)
      * mix(0.34, 0.24, light_mode) * (0.6 + 0.4 * intensity);
    color = mix(color, accent, accent_mix);

    color = mix(color, theme, (0.08 + 0.14 * intensity) * mix(1.0, 0.68, light_mode));

    // 中性色团：浅色模式混入近白、暗色模式混入近黑，由噪声 + 次褶皱驱动，
    // 在颜色之间留出大块明暗（Apple 动态壁纸那种呼吸感）。
    vec3 neutral = mix(vec3(0.035, 0.04, 0.07), vec3(0.97, 0.98, 1.0), light_mode);
    float neutral_field = 0.6 * n + 0.4 * (1.0 - fold2);
    // 浅色给未被色团覆盖的区域留一层近白底，压低深色输入在褶皱谷部的对比。
    float neutral_mix = mix(0.20 * light_mode, 0.62, smoothstep(0.32, 0.68, neutral_field));
    color = mix(color, neutral, neutral_mix);

    // 褶皱明暗：谷暗峰亮，给出曲面的体积感；浅色模式下收一点对比。
    float shade = mix(0.76, 1.07, smoothstep(0.0, 1.0, fold * 0.75 + fold2 * 0.25));
    color *= mix(shade, 1.0 + (shade - 1.0) * 0.45, light_mode);

    color = saturate_color(color, mix(mix(1.08, 1.26, intensity), mix(1.12, 1.26, intensity), light_mode));
    color = mix(color, light_tint, (0.045 + 0.055 * intensity) * light_mode);

    vec2 centered = uv - vec2(0.5);
    float vignette = smoothstep(0.92, 0.24, dot(centered, centered));
    color *= mix(
      mix(0.82, 1.04, vignette),
      mix(0.90, 1.06, vignette),
      light_mode
    );

    // Lift the light palette toward paper white, retaining the noise folds.
    color = mix(color, mix(vec3(1.0), color, 0.42) + 0.045, light_mode);
    float alpha = texture(u_texture, uv).a * u_opacity;
    frag_color = vec4(clamp(color, 0.0, 1.0), alpha);
  }
}
