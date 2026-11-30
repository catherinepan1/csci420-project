#version 150

out vec4 c;

uniform ivec2 resolution;

vec3 rainbowColor(float t)
{
    t = clamp(t, 0.0, 1.0);

    vec3 red = vec3(1.00, 0.05, 0.01);
    vec3 orange = vec3(1.00, 0.35, 0.0);
    vec3 yellow = vec3(1.00, 0.85, 0.05);
    vec3 green = vec3(0.10, 0.75, 0.20);
    vec3 cyan = vec3(0.05, 0.65, 0.85);
    vec3 blue = vec3(0.10, 0.25, 0.95);
    vec3 violet = vec3(0.55, 0.10, 0.80);

    // red-orange
    if (t < 0.07) return mix(red, orange, smoothstep(0.0, 0.07, t));

    // orange-yellow
    if (t < 0.3) return mix(orange,yellow, smoothstep(0.07, 0.3, t));

    // Keep a large section completely yellow
    if (t < 0.53) return yellow;

    // Transition from yellow into the thinner inner colors
    if (t < 0.66) return mix(yellow, green, smoothstep(0.53, 0.66, t));

    if (t < 0.78) return mix(green,cyan, smoothstep(0.66, 0.78, t));

    if (t < 0.90) return mix(cyan, blue, smoothstep(0.78, 0.90, t));

    return mix(blue, violet, smoothstep(0.90, 1.0, t));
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

    // Change coordinates from 0–1 to -1–1.
    uv = uv * 2.0 - 1.0;

    // Prevent stretching when the window is not square.
    uv.x *= float(resolution.x) / float(resolution.y);

    vec3 background = skyColor(uv);

    // Place the rainbow's circular center below the window.
    vec2 center = vec2(0.0, -1.5);
    vec2 fromCenter = uv - center;

    float radius = length(fromCenter);

    float middleRadius = 2.0;
    float rainbowWidth = 0.25;
    float halfWidth = rainbowWidth * 0.5;

    float outerRadius = middleRadius + halfWidth;
    float innerRadius = middleRadius - halfWidth;

    // Determine the color across the rainbow's width.
    float spectrumPosition = (outerRadius - radius) / rainbowWidth;

    // Apply a 1D five-sample Gaussian blur across the rainbow colors.
    // Kernel: [1, 4, 6, 4, 1] / 16
    float blurDistance = 0.08;

    vec3 spectrum =
    rainbowColor(spectrumPosition - 2.0 * blurDistance) * 0.0625 +
    rainbowColor(spectrumPosition - blurDistance) * 0.2500 +
    rainbowColor(spectrumPosition) * 0.3750 +
    rainbowColor(spectrumPosition + blurDistance) * 0.2500 +
    rainbowColor(spectrumPosition + 2.0 * blurDistance) * 0.0625;   

    // Produce soft inner and outer edges.
    float outerEdge = 1.0 - smoothstep(outerRadius - 0.05,outerRadius + 0.05, radius);

    float innerEdge = smoothstep(innerRadius - 0.025, innerRadius + 0.025, radius);

    float rainbowMask = outerEdge * innerEdge;

    // Fade the rainbow near its ends.
    float endFade = smoothstep(-0.02, 0.32, fromCenter.y);
    rainbowMask *= endFade;

    // Make the rainbow translucent instead of solid.
    float rainbowStrength = rainbowMask * 0.25;

    vec3 finalColor = mix(background, spectrum, rainbowStrength);

    // Add a subtle glow around the main rainbow.
    float distanceFromArc = abs(radius - middleRadius);

    float glow =
        exp(-distanceFromArc * distanceFromArc * 40.0)
        * endFade
        * 0.3;

    finalColor += spectrum * glow;

    // Brighten the sky inside the primary rainbow.
    float insideMask = 1.0 - smoothstep(innerRadius - 0.03, innerRadius + 0.03, radius);

    float insideEdgeDistance = abs(radius - innerRadius);

    float insideEdgeGlow = exp(-insideEdgeDistance * insideEdgeDistance * 25.0);

    float insideLight = insideMask * 0.05 + insideMask * insideEdgeGlow * 0.15;

    insideLight *= endFade;

    // Blend toward a slightly warm white.
    vec3 insideLightColor = vec3(1.0, 0.98, 0.90);

    finalColor = mix(finalColor,insideLightColor,insideLight);

    // Add a faint secondary rainbow outside the main one.
    float secondRadius = middleRadius + 0.4;
    float secondDistance = abs(radius - secondRadius);

    float secondMask = 1.0 - smoothstep(0.04, 0.095, secondDistance);

    secondMask *= endFade * 0.1;
    float secondWidth = 0.09;
    float secondInnerRadius = secondRadius - secondWidth * 0.5;

    float secondSpectrumPosition = clamp((radius - secondInnerRadius) / secondWidth, 0.0, 1.0);

    float secondBlurDistance = 0.15;

    // Apply a 1D five-sample Gaussian blur across the rainbow colors.
    // Kernel: [1, 4, 6, 4, 1] / 16
    vec3 secondColor = rainbowColor(secondSpectrumPosition - 2.0 * secondBlurDistance) * 0.0625 +
    rainbowColor(secondSpectrumPosition - secondBlurDistance) * 0.2500 +
    rainbowColor(secondSpectrumPosition) * 0.3750 +
    rainbowColor(secondSpectrumPosition + secondBlurDistance) * 0.2500 +
    rainbowColor(secondSpectrumPosition + 2.0 * secondBlurDistance) * 0.0625;

    float darkBandStart = outerRadius + 0.06;
    float darkBandEnd = secondInnerRadius - 0.06;
    float alexanderMask = smoothstep(darkBandStart, darkBandStart + 0.10, radius) * (1.0 - smoothstep(darkBandEnd - 0.10, darkBandEnd, radius));
    alexanderMask *= endFade;
    float darkBandStrength = 0.025;
    finalColor *= 1.0 - alexanderMask * darkBandStrength;

    // Blend the secondary rainbow into the sky.
    finalColor = mix(finalColor, secondColor, secondMask);

    // Soft glow close to the secondary rainbow.
    float secondCloseGlow = exp(-secondDistance * secondDistance * 50.0) * endFade * 0.08;

    finalColor += secondColor * secondCloseGlow;

    c = vec4(finalColor, 1.0);
}