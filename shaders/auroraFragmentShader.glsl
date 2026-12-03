#version 150

in vec2 ndc; 

out vec4 c;

uniform float fovY;          // vertical field of view, in radians
uniform float aspect;        // window width / height
uniform mat4 cameraRotation; // camera space -> world space (rotation only)
uniform float time;          // seconds, drives the animation
uniform float exposure;      // overall aurora brightness

const float AURORA_BOTTOM = 90.0;  // km: no aurora below this
const float AURORA_TOP    = 320.0; // km: nor above this
const int   NUM_LAYERS    = 80;    // altitude slices sampled per pixel

// ---------------------------------------------------------------- noise
// Cheap pseudo-random number in [0, 1) from a 2D point.
float hash(vec2 p)
{
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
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

// ------------------------------------------------------------ footprint
const float FOLD_SIZE   = 110.0; // km: how far the big folds swing the curtain toward/away from us
const float WIGGLE_SIZE = 50.0;  // km: total range of the smaller noise wiggles
const float HALF_WIDTH  = 7.0;   // km: curtain thickness (Gaussian falloff)

// Brightness of one curtain at ground position p = (x, z).
// The curtain is a wavy line z = center(x); brightness falls off as a Gaussian
// with distance from the line, so the curtain is a thin sheet a few km thick.
float curtain(vec2 p, float zOffset, float seed)
{
  // Center line part 1: a big slow fold drifting with time (cheap: just a sine).
  float fold = zOffset + FOLD_SIZE * sin(p.x * 0.006 + seed + 0.07 * time);

  // Speed-up, in the spirit of the paper's distance-field skipping: the noise
  // wiggles move the line at most WIGGLE_SIZE / 2 from the fold, and the sheet
  // is ~0 beyond 3 half-widths. So if we're farther than that from the fold,
  // no noise can bring the curtain here: skip all the expensive work.
  if (abs(p.y - fold) > 0.5 * WIGGLE_SIZE + 3.0 * HALF_WIDTH)
    return 0.0;

  // Center line part 2: noise wiggles on top of the fold.
  float center = fold + WIGGLE_SIZE * (fbm(vec2(p.x * 0.008 + seed, 0.05 * time)) - 0.5);
  float distanceToLine = p.y - center;
  float sheet = exp(-distanceToLine * distanceToLine / (HALF_WIDTH * HALF_WIDTH));

  // "Rays": fine vertical streaks along the curtain, flickering over time.
  float rays = 0.35 + 0.65 * noise(vec2(p.x * 0.09 + seed, 0.8 * time));

  // Patches: some stretches of the curtain are bright, some almost off.
  float patches = smoothstep(0.35, 0.75, fbm(vec2(p.x * 0.003 + seed, 0.03 * time)));

  return sheet * rays * patches;
}

// All curtains together. z is negative in front of the camera (it looks down -z).
float footprint(vec2 p)
{
  return curtain(p, -200.0, 0.0)
       + 0.8 * curtain(p, -380.0, 17.0)
       + 0.6 * curtain(p, -600.0, 41.0);
}

// ------------------------------------------------- height profile + color
// Vertical deposition profile: how much light each altitude gives off.
// Electrons stop abruptly at the bottom of the curtain (sharp lower edge near
// 100 km) and thin out gradually higher up (long exponential fade).
float heightProfile(float h)
{
  return smoothstep(AURORA_BOTTOM, 105.0, h) * exp(-(h - 105.0) / 55.0);
}

// Emission color by altitude: atomic oxygen glows green at ~100-180 km and red
// above ~200 km; nitrogen adds purple at the very bottom edge.
vec3 auroraColor(float h)
{
  const vec3 PURPLE = vec3(0.55, 0.15, 0.75);
  const vec3 GREEN  = vec3(0.15, 1.0, 0.45);
  const vec3 RED    = vec3(0.9, 0.12, 0.25);
  vec3 color = mix(GREEN, RED, smoothstep(160.0, 260.0, h));
  return mix(PURPLE, color, smoothstep(92.0, 108.0, h));
}

// -------------------------------------------------------- sky and ground
vec3 nightSky(vec3 w)
{
  vec3 horizon = vec3(0.035, 0.05, 0.09);
  vec3 zenith  = vec3(0.005, 0.008, 0.025);
  vec3 sky = mix(horizon, zenith, sqrt(clamp(w.y, 0.0, 1.0)));

  // Stars: split the sky into tiny cells and light up a few at random.
  vec2 cell = floor(vec2(atan(w.x, -w.z), asin(w.y)) * 300.0);
  float star = step(0.996, hash(cell));
  float twinkle = 0.6 + 0.4 * sin(time * 3.0 + 50.0 * hash(cell + 7.0));
  return sky + vec3(star * twinkle * 0.8);
}

vec3 ground(vec3 w)
{
  // Dark snowy ground that faintly reflects the green glow near the horizon
  return mix(vec3(0.03, 0.06, 0.06), vec3(0.01, 0.015, 0.02), clamp(-w.y * 4.0, 0.0, 1.0));
}

void main()
{
  // 1. View direction w for this fragment (same pinhole camera as the rainbow).
  float tanHalfFov = tan(0.5 * fovY);
  vec3 dirCamera = normalize(vec3(ndc.x * tanHalfFov * aspect, ndc.y * tanHalfFov, -1.0));
  vec3 w = normalize((cameraRotation * vec4(dirCamera, 0.0)).xyz);

  if (w.y <= 0.0)
  {
    c = vec4(ground(w), 1.0);
    return;
  }

  // 2. March up through the aurora layer in equal altitude steps. For each
  // altitude h, find where the view ray is at that height:
  //   point = w * (h / w.y)   (the camera is at the origin, on the ground)
  // and look up the footprint there. Using the same footprint at every
  // altitude is what stretches it into vertical curtains.
  float layerHeight = (AURORA_TOP - AURORA_BOTTOM) / float(NUM_LAYERS);

  // Length of ray inside one layer: a ray close to the horizon travels much
  // farther through each slice, so it collects more light (that's why real
  // aurorae look brightest low in the sky). Clamped so it can't blow up.
  float pathPerLayer = layerHeight / max(w.y, 0.08);

  // Shift the starting altitude by a random fraction of a layer per pixel. This
  // trades visible banding between slices for fine noise, which the eye ignores.
  float jitter = hash(ndc * 100.0 + fract(time));

  vec3 light = vec3(0.0);
  for (int i = 0; i < NUM_LAYERS; i++)
  {
    float h = AURORA_BOTTOM + (float(i) + jitter) * layerHeight;
    vec3 point = w * (h / w.y);
    float density = footprint(point.xz);
    // Emission only: add color * brightness * distance traveled in this slice
    light += auroraColor(h) * heightProfile(h) * density * pathPerLayer;
  }

  // Fade out very far away (thick air near the horizon dims everything).
  light *= smoothstep(0.0, 0.12, w.y);

  // 3. Add the aurora's light to the night sky. 1 - exp(-x) is a soft
  // tone-map: linear for faint light, never brighter than 1 for bright light.
  vec3 color = nightSky(w) + (1.0 - exp(-light * exposure));

  c = vec4(color, 1.0);
}
