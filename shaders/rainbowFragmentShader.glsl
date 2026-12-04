#version 150

out vec4 c;

uniform ivec2 resolution;

// ---------------------------------------------------------------------------
// Rainbow by volume rendering, following Sadeghi et al., "Physically-Based
// Simulation of Rainbows" (UCSD, ACM TOG 2012).
// ---------------------------------------------------------------------------

const float PI = 3.14159265;

// drop/phase function settings
const float DROP_RADIUS_MM = 0.4;     // radius of raindrop based on Table II of paper
const int   NUM_WAVELENGTHS = 32;     // samples between 400 and 700 nm
const int   NUM_RAYS = 48;            // rays traced through the drop per wavelength
const float RAY_SPAN_DEG = 7.0;       // rays are aimed within +/- this of the rainbow ray
const float SUN_SIGMA = 0.125;        // sun is 0.5 deg wide, so +/- 2 sigma -> 0.5/4 = 0.125

// Paper Table II: Gaussian standard deviation (degrees) for radius 0.1, 0.2, ... 1.0 mm.
const float DIFFRACTION_SIGMA[10] = float[10](
    0.70, 0.45, 0.30, 0.25, 0.22, 0.20, 0.18, 0.17, 0.16, 0.15);

// Average of wavelengthToRGB over the samples, so an even mix comes out white.
const vec3 SPECTRUM_AVERAGE = vec3(0.56213, 0.49333, 0.33398);

// Scales the phase function so the primary bow peaks near 1 for a 0.4 mm drop.
const float PHASE_NORM = 157.6;

// camera
const float TAN_HALF_FOV = 0.5;
const vec2  ANTISOLAR_UV = vec2(0.0, -1.2);   // where the bow's center sits on screen

// rain volume (meters)
const float CAMERA_HEIGHT = 2.0;
const float RAIN_NEAR = 40.0;       // no rain closer than this
const float RAIN_FAR = 3000.0;
const float RAIN_TOP = 1500.0;      // top of the rain layer
const float RAIN_EXTINCTION = 0.0002;   // average extinction per meter
const int   MARCH_STEPS = 24;

// look 
const float RAINBOW_GAIN = 1.5;
const float HAZE_AMOUNT = 0.5;
const vec3  HAZE_COLOR = vec3(0.60, 0.64, 0.70);
const vec3  SUN_COLOR = vec3(1.0, 0.98, 0.92);

// ---------------------------------------------------------------------------

// Color

// Wavelength (nm) to approximate linear RGB.
vec3 wavelengthToRGB(float w)
{
    if (w < 440.0) return vec3(-(w - 440.0) / 60.0, 0.0, 1.0);
    if (w < 490.0) return vec3(0.0, (w - 440.0) / 50.0, 1.0);
    if (w < 510.0) return vec3(0.0, 1.0, -(w - 510.0) / 20.0);
    if (w < 580.0) return vec3((w - 510.0) / 70.0, 1.0, 0.0);
    if (w < 645.0) return vec3(1.0, -(w - 645.0) / 65.0, 0.0);
    return vec3(1.0, 0.0, 0.0);
}

// Index of refraction of water: Cauchy fit n = A + B / lambda^2 through the
// paper's values n(400 nm) = 1.3445 and n(700 nm) = 1.3314.
float waterIOR(float lambda)
{
    return 1.32505 + 3112.0 / (lambda * lambda);
}

// 1. Ray tracing one drop

// Unpolarized Fresnel reflectance for light going from index n1 into n2.
float fresnel(float cosI, float n1, float n2)
{
    float sinT = n1 / n2 * sqrt(max(0.0, 1.0 - cosI * cosI));
    if (sinT >= 1.0) return 1.0;            // total internal reflection
    float cosT = sqrt(1.0 - sinT * sinT);
    float rs = (n1 * cosI - n2 * cosT) / (n1 * cosI + n2 * cosT);
    float rp = (n1 * cosT - n2 * cosI) / (n1 * cosT + n2 * cosI);
    return 0.5 * (rs * rs + rp * rp);
}

// Trace one ray through a unit sphere (the drop). Light travels along +x and
// the ray's impact parameter is b. Because the sphere is symmetric, one 2D slice
// is enough. k = number of internal reflections (1 = primary, 2 = secondary).
// Returns the ray's energy weight (including the ring area factor b) and the
// angle in degrees between the incoming and outgoing direction.
float traceDrop(float b, float n, int k, out float scatterDeg)
{
    vec2 dir = vec2(1.0, 0.0);
    vec2 p = vec2(-sqrt(1.0 - b * b), b);   // first hit, on the unit circle
    vec2 normal = p;                        // outward normal
    float weight = b;

    // Refract in.
    weight *= 1.0 - fresnel(-dot(dir, normal), 1.0, n);
    dir = refract(dir, normal, 1.0 / n);

    // Fly across the drop; reflect k times, then refract out.
    for (int bounce = 0; bounce <= k; bounce++)
    {
        p += dir * (-2.0 * dot(p, dir));    // chord to the far side of the circle
        normal = -p;                        // inward normal, opposes dir
        float F = fresnel(-dot(dir, normal), n, 1.0);

        if (bounce < k)
        {
            weight *= F;
            dir = reflect(dir, normal);
        }
        else
        {
            weight *= 1.0 - F;
            dir = refract(dir, normal, n);
        }
    }

    scatterDeg = degrees(acos(clamp(dir.x, -1.0, 1.0)));
    return weight;
}

// Closed-form angle from the antisolar point (degrees) for the bow with k
// internal reflections. Used ONLY to decide where to aim rays and which pixels
// can be skipped, not to color anything.
float bowAngleDeg(float n, float k)
{
    float i = acos(sqrt((n * n - 1.0) / (k * k + 2.0 * k)));
    float r = asin(sin(i) / n);
    return degrees(abs(k * PI + 2.0 * i - 2.0 * (k + 1.0) * r - PI));
}

// Gaussian blur width (degrees) from the drop radius, interpolating Table II.
float diffractionSigma(float radiusMM)
{
    float x = clamp((radiusMM - 0.1) / 0.1, 0.0, 9.0);
    int i0 = int(floor(x));
    int i1 = min(i0 + 1, 9);
    return mix(DIFFRACTION_SIGMA[i0], DIFFRACTION_SIGMA[i1], x - float(i0));
}

// 2. Phase function (as RGB) at one angle from the antisolar point

vec3 phaseRGB(float angleDeg, int k, float sigma)
{
    float fk = float(k);

    // Skip pixels far from this bow: nothing lands there (checked < 0.002% of
    // the peak).
    float a0 = bowAngleDeg(waterIOR(400.0), fk);
    float a1 = bowAngleDeg(waterIOR(700.0), fk);
    float lo = min(a0, a1) - 4.0 * sigma;
    float hi = max(a0, a1) + 4.0 * sigma;
    if (k == 1) lo -= 1.5;      // lit side of the primary is the inside
    else        hi += 2.6;      // lit side of the secondary is the outside
    if (angleDeg < lo || angleDeg > hi) return vec3(0.0);

    float dI = 2.0 * radians(RAY_SPAN_DEG) / float(NUM_RAYS);
    vec3 result = vec3(0.0);

    for (int j = 0; j < NUM_WAVELENGTHS; j++)
    {
        float lambda = 400.0 + 300.0 * (float(j) + 0.5) / float(NUM_WAVELENGTHS);
        float n = waterIOR(lambda);

        // Aim the ray fan around the rainbow ray (where rays bunch up).
        float i0 = acos(sqrt((n * n - 1.0) / (fk * fk + 2.0 * fk)));

        float energy = 0.0;
        for (int m = 0; m < NUM_RAYS; m++)
        {
            float s = (float(m) + 0.5) / float(NUM_RAYS) * 2.0 - 1.0;
            float i = i0 + radians(RAY_SPAN_DEG) * s;     // incidence angle
            float b = sin(i);                             // impact parameter

            float scatterDeg;
            float w = traceDrop(b, n, k, scatterDeg);
            w *= cos(i) * dI;                             // db = cos(i) di

            // Where this ray lands, smoothed by diffraction (Gaussian).
            float rayAngle = 180.0 - scatterDeg;          // from antisolar point
            float d = (angleDeg - rayAngle) / sigma;
            energy += w * exp(-0.5 * d * d) / (sigma * 2.5066283);
        }

        // Energy per solid angle, then into RGB for this wavelength.
        energy /= sin(radians(angleDeg));
        result += energy * wavelengthToRGB(lambda) / SPECTRUM_AVERAGE
                / float(NUM_WAVELENGTHS);
    }

    return result * PHASE_NORM;
}

// 3. Rain volume marching

float hash2(vec2 p)
{
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float valueNoise(vec2 p)
{
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash2(i);
    float b = hash2(i + vec2(1.0, 0.0));
    float cc = hash2(i + vec2(0.0, 1.0));
    float d = hash2(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(cc, d, f.x), f.y);
}

float fbm(vec2 p)
{
    return 0.65 * valueNoise(p) + 0.35 * valueNoise(p * 2.1 + vec2(7.3, 1.7));
}

// Rain extinction (1/m) at a world position: patchy shafts that thin out near
// the top of the layer.
float rainDensity(float x, float z, float height)
{
    float shafts = smoothstep(0.25, 0.75, fbm(vec2(x, z) / 800.0));
    float topFade = 1.0 - smoothstep(0.6 * RAIN_TOP, RAIN_TOP, height);
    return RAIN_EXTINCTION * (0.4 + 1.2 * shafts) * topFade;
}

// create sky gradient
vec3 skyColor(vec2 uv)
{
    float height = clamp(uv.y * 0.5 + 0.5, 0.0, 1.0);

    vec3 horizon = vec3(0.62, 0.76, 0.88);
    vec3 upperSky = vec3(0.1, 0.4, 0.8);

    vec3 sky = mix(horizon, upperSky, height);

    float warmHorizon = 1.0 - smoothstep(0.0, 0.25, height);

    sky += vec3(0.10, 0.07, 0.02) * warmHorizon;

    return sky;
}

void main()
{
    vec2 uv = gl_FragCoord.xy / vec2(resolution);

    // Change coordinates from 0-1 to -1-1.
    uv = uv * 2.0 - 1.0;

    // Prevent stretching when the window is not square.
    uv.x *= float(resolution.x) / float(resolution.y);

    vec3 background = skyColor(uv);

    // Rectilinear camera. 'antisolar' is the direction the sunlight travels
    // (sun behind the viewer, on the horizon), which is the center of the bow.
    vec3 viewDir = normalize(vec3(uv * TAN_HALF_FOV, 1.0));
    vec3 antisolar = normalize(vec3(ANTISOLAR_UV * TAN_HALF_FOV, 1.0));
    vec3 up = vec3(0.0, antisolar.z, -antisolar.y);   // world up, in view space

    // Angle between the view direction and the antisolar point. The scattering
    // angle of a drop is 180 degrees minus this.
    float angle = degrees(acos(clamp(dot(viewDir, antisolar), -1.0, 1.0)));

    // phase function (depends only on the view direction)
    float dropSigma = diffractionSigma(DROP_RADIUS_MM);
    const float RAINBOW_WIDTH = 1.0;
    float sigma = sqrt(dropSigma * dropSigma + SUN_SIGMA * SUN_SIGMA) * RAINBOW_WIDTH;

    vec3 phase = phaseRGB(angle, 1, sigma)            // primary: 1 reflection
               + phaseRGB(angle, 2, 2.0 * sigma);     // secondary: 2x diffraction blur

    // bounding volume: a slab of rain between the ground and RAIN_TOP
    float dy = dot(viewDir, up);
    float tHi = RAIN_FAR;
    if (dy > 1e-4)       tHi = min(tHi, (RAIN_TOP - CAMERA_HEIGHT) / dy);
    else if (dy < -1e-4) tHi = min(tHi, CAMERA_HEIGHT / (-dy));   // hits the ground
    float tLo = RAIN_NEAR;
    float dt = max(tHi - tLo, 0.0) / float(MARCH_STEPS);

    // raymarch: single scattering 
    float transmittance = 1.0;
    float scattered = 0.0;      // sum of transmittance * (1 - exp(-tau)) along the ray

    for (int s = 0; s < MARCH_STEPS; s++)
    {
        float t = tLo + (float(s) + 0.5) * dt;
        float x = viewDir.x * t;                      // horizontal position
        float z = dot(viewDir, antisolar) * t;        // distance along the horizon
        float height = CAMERA_HEIGHT + dy * t;

        float tau = rainDensity(x, z, height) * dt;
        scattered += transmittance * (1.0 - exp(-tau));
        transmittance *= exp(-tau);
    }

    // Light reaches the region inside the primary bow and not the dark band
    // between the bows (Alexander's dark band). Stand-in for the rays outside
    // the window traced above.
    float insideMask = 1.0 - smoothstep(40.0, 42.5, angle);
    float alexanderMask = smoothstep(42.5, 44.0, angle)
                        * (1.0 - smoothstep(49.0, 50.5, angle));
    float backgroundPhase = 1.0 + 0.4 * insideMask - 0.3 * alexanderMask;

    vec3 haze = HAZE_COLOR * (scattered * backgroundPhase * HAZE_AMOUNT);
    vec3 rainbow = SUN_COLOR * phase * (scattered * RAINBOW_GAIN);

    vec3 finalColor = background * transmittance + haze + rainbow;

    c = vec4(clamp(finalColor, 0.0, 1.0), 1.0);
}
