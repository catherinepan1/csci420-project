#version 150

// Aurora borealis in one full-screen pass.
// Inspired by Toni Sagrista's "Rendering aurorae and nebulae" (2024), but

// thin vertical sheet standing on a wavy closed track around the viewer, given
// in polar form: distance D(phi) for each compass direction phi. For a pixel
// looking in direction phi at elevation angle e, the view ray hits that sheet
// at exactly one altitude:
//     h = D(phi) * tan(e)
// so we can evaluate each curtain directly at that one point, with no
// marching loop. The brightness then depends on:
//   - the altitude h (how bright and what color the aurora glows up there),
//   - streaks and patches along the curtain (noise in phi),
//   - how much of the sheet the ray passes through: a ray that grazes a fold
//     edge-on travels through much more glowing gas, which is why real
//     aurora folds have bright vertical edges.
// Units are kilometers. The ground is flat (fine for a view from one spot).

in vec2 ndc; // this fragment's screen position, -1..1 in x and y

out vec4 c;

uniform float fovY;          // vertical field of view, in radians
uniform float aspect;        // window width / height
uniform mat4 cameraRotation; // camera space -> world space (rotation only)
const float SEED = 40.0;
uniform float exposure;      // overall aurora brightness

const int   NUM_CURTAINS = 4;
const float PI = 3.14159265;

// ---------------------------------------------------------------- noise
// Cheap pseudo-random number in [0, 1) from a 2D point.
float hash(vec2 p)
{
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Two random numbers in [0, 1) from a 2D point, without sin(). Used for the
// stars: the sin()-based hash above loses precision for large inputs on the
// GPU, so neighboring star cells got related values. (This is the common
// "hash without sine" construction by Dave Hoskins.)
vec2 starHash(vec2 p)
{
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy);
}

// Smooth value noise: random values on a grid, blended with a smooth curve.
float noise(vec2 p)
{
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

// Fractal noise: 3 octaves, each twice the frequency and half the strength.
// Normalized to 0..1.
float fbm(vec2 p)
{
  float sum = 0.0;
  float amplitude = 0.5;
  for (int i = 0; i < 3; i++)
  {
    sum += amplitude * noise(p);
    p *= 2.0;
    amplitude *= 0.5;
  }
  return sum / 0.875;
}

// ---------------------------------------------------------- curtain track
// Distance (km) from the viewer to curtain number k in compass direction phi
// (radians, 0 = straight ahead). Each curtain is farther out than the last,
// and swings in and out with a slow sine "fold" plus noise wiggles.
float trackDistance(float phi, float k)
{
  float base = 170.0 + 150.0 * k;
  float folds = 0.28 * sin(2.6 * phi + 1.9 * k + 0.06 * SEED)
              + 0.30 * (fbm(vec2(4.0 * phi + 11.0 * k, 0.05 * SEED)) - 0.5);
  return base * (1.0 + folds);
}

// ------------------------------------------------------ altitude response
// How brightly the curtain glows at altitude h (km), given where its bottom
// edge is. The bottom edge is sharp (a quick ramp up) and is the brightest
// part; above it there is a long, slow fade that reaches the red heights.
float glowAtAltitude(float h, float bottom)
{
  float above = h - bottom;
  float edge = smoothstep(-2.0, 3.0, above);
  return edge * (0.7 * exp(-above / 70.0) + 0.9 * exp(-max(above, 0.0) / 8.0));
}

// Color by altitude. These follow what real aurorae look like: green from
// oxygen low down, red from oxygen very high up, a pink/purple hint from
// nitrogen right at the bottom edge.
vec3 colorAtAltitude(float h, float bottom)
{
  const vec3 PINK  = vec3(0.85, 0.25, 0.65);
  const vec3 GREEN = vec3(0.15, 1.0, 0.45);
  const vec3 RED   = vec3(0.85, 0.1, 0.3);
  vec3 color = mix(GREEN, RED, smoothstep(bottom + 45.0, bottom + 130.0, h));
  return mix(PINK, color, 0.4 + 0.6 * smoothstep(bottom - 1.0, bottom + 4.0, h));
}

// ------------------------------------------------------------ one curtain
// Light from curtain k along view direction w.
//   phi       : compass direction of w
//   tanElev   : tan(elevation angle) of w
//   pathScale : extra path length from looking up at an angle, 1 / cos(elevation)
vec3 curtainLight(float k, float phi, float tanElev, float pathScale)
{
  // Where (in km) the view ray hits this curtain's sheet.
  float D = trackDistance(phi, k);
  float h = D * tanElev; // altitude of the hit point

  // Bottom edge height varies a little along the curtain.
  float bottom = 95.0 + 8.0 * noise(vec2(1.5 * phi + 7.0 * k, 0.1 * SEED));
  if (h < bottom - 2.0 || h > bottom + 250.0)
    return vec3(0.0); // ray passes under or far above the glowing part

  // Grazing factor. The track is r = D(phi); its slope is dD/dphi. The view ray
  // runs straight out from the viewer (radially), and it crosses the sheet at
  // an angle whose sine is D / sqrt(D^2 + D'^2). A thin sheet of thickness T
  // is crossed over a length T / sin(angle), so edge-on folds get brighter.
  const float EPS = 0.002;
  float slope = (trackDistance(phi + EPS, k) - trackDistance(phi - EPS, k)) / (2.0 * EPS);
  float grazing = min(sqrt(1.0 + (slope * slope) / (D * D)), 6.0);

  // Streaks: thin vertical rays. Noise along the curtain's own length in km
  // (phi * D), so streaks are the same physical width near and far.
  float alongKm = phi * D;
  float streaks = 0.25 + 0.75 * pow(noise(vec2(0.12 * alongKm + 31.0 * k, 0.5 * SEED)), 2.0);

  // Faint bands across the streaks, so they aren't perfectly smooth top to bottom.
  float ripple = 0.8 + 0.2 * sin(0.09 * h + 2.2 * SEED + 8.0 * noise(vec2(0.02 * alongKm, k)));

  // Patches: some stretches of the curtain are bright, some almost off.
  float patches = smoothstep(0.32, 0.72, fbm(vec2(1.6 * phi + 5.0 * k, 0.04 * SEED)));

  // Farther curtains are a little dimmer.
  float strength = 1.0 / (1.0 + 0.35 * k);

  return colorAtAltitude(h, bottom) * glowAtAltitude(h, bottom)
       * streaks * ripple * patches * grazing * pathScale * strength;
}

// -------------------------------------------------------- sky and ground
vec3 nightSky(vec3 w)
{
  vec3 horizon = vec3(0.035, 0.05, 0.09);
  vec3 zenith  = vec3(0.005, 0.008, 0.025);
  vec3 sky = mix(horizon, zenith, sqrt(clamp(w.y, 0.0, 1.0)));

  // Stars: split the sky (by compass direction and elevation) into cells,
  // put at most one star in each cell, at a random spot inside it, and draw
  // it as a small round dot. One star per cell keeps stars from clumping into
  // pairs, which happened when each lit cell was itself the star.
  vec2 grid = vec2(atan(w.x, -w.z), asin(w.y)) * 60.0;
  vec2 cell = floor(grid);
  vec2 random1 = starHash(cell);          // x: is there a star? y: how bright
  vec2 random2 = starHash(cell + 17.0);   // where in the cell the star sits
  vec2 center = 0.15 + 0.7 * random2;     // keep away from cell edges
  // Distance to the star center. Compass cells get narrower higher up
  // (by cos(elevation)), so scale x to keep the dots round on screen.
  vec2 offset = (fract(grid) - center) * vec2(length(w.xz), 1.0);
  float roundDot = smoothstep(0.11, 0.03, length(offset));
  float star = step(0.9, random1.x) * roundDot * (0.4 + 0.6 * random1.y);
  return sky + vec3(star);
}

vec3 ground(vec3 w)
{
  return mix(vec3(0.03, 0.06, 0.06), vec3(0.01, 0.015, 0.02), clamp(-w.y * 4.0, 0.0, 1.0));
}

void main()
{
  // 1. View direction w for this fragment, from a pinhole camera looking down
  // -z, rotated into world space.
  float tanHalfFov = tan(0.5 * fovY);
  vec3 dirCamera = normalize(vec3(ndc.x * tanHalfFov * aspect, ndc.y * tanHalfFov, -1.0));
  vec3 w = normalize((cameraRotation * vec4(dirCamera, 0.0)).xyz);

  if (w.y <= 0.0)
  {
    c = vec4(ground(w), 1.0);
    return;
  }

  // 2. Describe w by compass direction and elevation.
  float horizontal = max(length(w.xz), 1e-4);
  float phi = atan(w.x, -w.z);           // 0 = straight ahead, +-PI = behind
  float tanElev = w.y / horizontal;       // tan(elevation angle)
  float pathScale = min(1.0 / horizontal, 4.0); // 1 / cos(elevation)

  // The display covers the northern sky: fade it out toward the south (behind
  // the starting view), which also hides the seam where phi wraps at +-PI.
  float northern = smoothstep(2.7, 1.7, abs(phi));

  // 3. Add up the light of all curtains (aurorae glow but don't block light).
  vec3 light = vec3(0.0);
  for (int k = 0; k < NUM_CURTAINS; k++)
    light += curtainLight(float(k), phi, tanElev, pathScale);
  light *= northern;

  // Thick air near the horizon dims everything.
  light *= smoothstep(0.0, 0.1, w.y);

  // 4. Soft tone map: 1 - exp(-x) is linear for faint light and never goes
  // past 1 for bright light.
  vec3 color = nightSky(w) + (1.0 - exp(-light * exposure));

  c = vec4(color, 1.0);
}
