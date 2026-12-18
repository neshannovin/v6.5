#version 460 core
#include <flutter/runtime_effect.glsl>

// Float offsets must match _HoleFrameState._render in black_hole.dart.
uniform vec2 uSize;
uniform float uTime;
uniform float uExposure;
uniform float uWarp;
uniform float uError;
out vec4 fragColor;

const float PI = 3.14159265359;
const float TAU = 6.28318530718;

float hash21(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
             mix(hash21(i + vec2(0.0, 1.0)),
                 hash21(i + vec2(1.0)), f.x), f.y);
}

vec3 sky(vec3 direction) {
  vec2 sphere = vec2(atan(direction.z, direction.x) / TAU + 0.5,
                     asin(clamp(direction.y, -1.0, 1.0)) / PI + 0.5);
  // A faint, dusty galactic plane; not a saturated purple nebula.
  float band = exp(-abs(direction.y + direction.x * 0.22) * 15.0);
  float dust = noise(sphere * vec2(110.0, 75.0));
  vec3 light = vec3(0.0016, 0.0023, 0.0040);
  light += vec3(0.020, 0.023, 0.029) * band * dust * dust;
  for (int layer = 0; layer < 3; layer++) {
    float scale = 170.0 + float(layer) * 157.0;
    vec2 grid = sphere * vec2(scale * 2.0, scale);
    vec2 cell = floor(grid);
    vec2 local = fract(grid);
    // Neighbour lookup prevents hard clipping as a star crosses a cell edge.
    for (int y = -1; y <= 1; y++) {
      for (int x = -1; x <= 1; x++) {
        vec2 offset = vec2(float(x), float(y));
        vec2 id = cell + offset;
        float seed = hash21(id + float(layer) * 19.1);
        vec2 point = vec2(hash21(id + 4.7), hash21(id + 27.3));
        vec2 delta = local - offset - point;
        float radius = mix(0.014, 0.10, pow(seed, 12.0));
        float aa = clamp(scale / max(uSize.y, 1.0) * 0.10, 0.018, 0.16);
        float star = 1.0 - smoothstep(radius, radius + aa, length(delta));
        float exists = step(0.945 - 0.018 * float(layer), seed);
        vec3 tint = mix(vec3(0.62, 0.76, 1.0), vec3(1.0, 0.83, 0.63),
                        hash21(id + 1.8));
        light += tint * star * exists * (0.32 + 1.7 * pow(seed, 18.0));
      }
    }
  }
  return light;
}

vec3 diskEmission(vec3 p, vec3 ray) {
  float r = length(p.xz);
  float azimuth = atan(p.z, p.x);
  float orbit = uTime * (0.10 + 0.68 * uWarp) / pow(r / 3.0, 1.5);
  float radial = smoothstep(2.95, 3.3, r) * (1.0 - smoothstep(6.1, 8.6, r));
  float bands = 0.66 + 0.18 * sin(r * 34.0 + sin(azimuth * 7.0 - orbit) * 1.6);
  float turbulence = noise(vec2(r * 12.0, azimuth * 9.0 - orbit * 4.0));
  float filaments = 0.74 + 0.26 * sin(azimuth * 57.0 - orbit * 13.0 + r * 18.0);
  vec3 tangent = normalize(vec3(-p.z, 0.0, p.x));
  float beta = sqrt(0.5 / max(r - 1.0, 1.0));
  float doppler = sqrt(1.0 - beta * beta) /
      max(0.35, 1.0 - beta * dot(tangent, -normalize(ray)));
  float gravitationalRedshift = sqrt(max(0.01, 1.0 - 1.0 / r));
  float shift = doppler * gravitationalRedshift;
  vec3 warm = mix(vec3(1.0, 0.27, 0.055), vec3(1.0, 0.83, 0.53),
                   clamp(shift * 0.7, 0.0, 1.0));
  warm = mix(warm, vec3(0.82, 0.91, 1.0), smoothstep(1.05, 1.6, shift) * 0.72);
  warm = mix(warm, vec3(1.0, 0.065, 0.018), uError * 0.85);
  float emissivity = pow(3.0 / max(r, 3.0), 2.2);
  return warm * radial * emissivity * bands * (0.5 + turbulence) * filaments *
      pow(doppler, 3.0) * (0.65 + uExposure * 4.2);
}

void main() {
  vec2 pixel = FlutterFragCoord().xy;
  vec2 uv = (pixel - uSize * 0.5) / max(uSize.y, 1.0);
  uv.y = -uv.y;
  float angle = -0.055;
  uv = mat2(cos(angle), -sin(angle), sin(angle), cos(angle)) * uv;
  float drift = sin(uTime * 0.025);
  // Rs = 1. The disk begins at the Schwarzschild ISCO (3 Rs).
  vec3 origin = vec3(sin(uTime * 0.017) * 0.22, 2.65 + drift * 0.13,
                     18.0 - uWarp * 1.1);
  vec3 forward = normalize(-origin);
  vec3 right = normalize(cross(forward, vec3(0.0, 1.0, 0.0)));
  vec3 up = cross(right, forward);
  float screenRadius = length(uv);
  vec2 tunnelUV = uv * (1.0 - uWarp * 0.14 /
      (1.0 + screenRadius * screenRadius * 35.0));
  vec3 velocity = normalize(forward * 1.42 + right * tunnelUV.x + up * tunnelUV.y);
  vec3 position = origin;
  vec3 angularMomentum = cross(origin, velocity);
  float h2 = dot(angularMomentum, angularMomentum);
  float impact = sqrt(h2);
  vec3 radiance = vec3(0.0);
  float transmission = 1.0;
  float captured = 0.0;
  float escaped = 0.0;
  // Constant bound, no textures/derivatives/extensions, <= 56 geodesic steps.
  // Approximate Schwarzschild null-geodesic acceleration:
  // d²r/dλ² = -3/2 Rs |r × dr/dλ|² r / |r|⁵.
  // This is a cinematic finite-step approximation, not a scientific renderer.
  for (int i = 0; i < 56; i++) {
    if (captured < 0.5 && escaped < 0.5) {
      float r2 = dot(position, position);
      float r = sqrt(r2);
      float ds = clamp(r * 0.145, 0.045, 1.15);
      vec3 acceleration = -1.5 * h2 * position / max(r2 * r2 * r, 0.08);
      vec3 nextVelocity = velocity + acceleration * ds;
      vec3 nextPosition = position + (velocity + nextVelocity) * (0.5 * ds);
      // Each plane crossing samples a thin disk. Deflected rays encounter its
      // far side above AND below the shadow without hand-drawing those arcs.
      if (position.y * nextPosition.y < 0.0) {
        float fraction = position.y / (position.y - nextPosition.y);
        vec3 hit = mix(position, nextPosition, fraction);
        float diskRadius = length(hit.xz);
        if (diskRadius > 2.95 && diskRadius < 8.6) {
          radiance += diskEmission(hit, velocity) * transmission;
          transmission *= 0.18;
        }
      }
      position = nextPosition;
      velocity = nextVelocity;
      float nextR2 = dot(position, position);
      if (nextR2 < 1.030225) captured = 1.0;
      if (nextR2 > 576.0) escaped = 1.0;
    }
  }
  // Escaping direction is the lensed celestial sphere. Captured rays are black.
  radiance += sky(normalize(velocity)) * transmission * (1.0 - captured);
  // Unresolved higher-order images at b_critical = sqrt(27)/2 Rs.
  float ringWidth = max(0.015, 18.0 / (1.42 * uSize.y) * 0.65);
  float photonRing = exp(-abs(impact - 2.598076) / ringWidth);
  vec3 ringColor = mix(vec3(1.0, 0.76, 0.44), vec3(1.0, 0.09, 0.025), uError);
  radiance += ringColor * photonRing * (0.17 + uExposure * 0.65);
  // Anamorphic scattering, restrained enough to preserve the black shadow.
  float horizontal = exp(-abs(uv.y) * 120.0) * exp(-abs(uv.x) * 1.7);
  radiance += ringColor * horizontal * (0.022 + uExposure * 0.09) *
      smoothstep(0.18, 0.28, screenRadius);
  float polar = atan(uv.y, uv.x);
  float streak = pow(0.5 + 0.5 * sin(polar * 127.0 +
      sin(polar * 31.0) * 3.0), 22.0);
  float travel = pow(0.5 + 0.5 * sin(17.0 / (screenRadius + 0.16) -
      uTime * 5.5), 8.0);
  float warpMask = smoothstep(0.23, 0.36, screenRadius);
  radiance += vec3(0.29, 0.48, 0.64) * streak * travel *
      uWarp * 0.38 * warpMask;
  float flicker = 1.0 - uError * (0.035 + 0.035 * sin(uTime * 4.3));
  float pulse = 1.0 + uExposure * 0.025 * sin(uTime * 0.65);
  vec3 color = vec3(1.0) - exp(-radiance * flicker * pulse);
  color = pow(max(color, vec3(0.0)), vec3(0.85));
  float grain = hash21(pixel + floor(uTime * 12.0) * 13.17) - 0.5;
  color += grain * 0.012;
  vec2 vignetteUV = (pixel / uSize - 0.5) * vec2(1.0, 0.72);
  color *= 1.0 - smoothstep(0.22, 0.76, length(vignetteUV)) * 0.65;
  fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
