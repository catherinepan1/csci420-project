#version 150

#define PI 3.14159265359f

out vec4 c;

uniform ivec2 resolution;
uniform vec3 light_direction;
uniform float g;

const int MAX_STEPS = 300;
const float step_size = 0.05f;

// Cloud material coefficients
const float absorption_coefficient = 0.05f;
const float scattering_coefficient = 0.3f;
const float extinction_coefficient = absorption_coefficient + scattering_coefficient;
// const float g = 0.8f; // for Henyey-Greenstein phase function

// Light + background properties
const vec3 background_color = vec3(0.506, 0.761, 0.89); // Background color 
const vec3 light_color = vec3(1.0, 1.0, 1.0); // Color of the light source
vec3 light_dir = normalize(light_direction); // Direction of the light source

///////////////////////////
// Helpers
///////////////////////////

// Helper to compute Beer's law attenuation
float beers(float distance, float density, float attenuation) {
  return exp(-distance * density * attenuation);
}

// Helper to compute Henyey-Greenstein phase function for scattering
float henyey_greenstein(float cos_theta, float g) {
  float numerator = 1.0f - g * g;
  float denominator = pow(1 + g * g - 2 * g * cos_theta, 1.5f);
  return (1.0f / (4.0f * PI)) * (numerator / denominator);
}

float get_density(vec3 pos) {
  // Compute the density of the volume at the given position
  // Placeholder - I'm just rendering a constant density sphere for now centered at the origin with radius 0.7
  if (length(pos) > 0.7f) {
	return 0.0f;
  }
  return 1.0f;
}

///////////////////////////
// Marching functions
///////////////////////////

// March camera ray towards light and return accumulated density of the volume
float march_light_ray(vec3 ray_origin, vec3 ray_dir) {
  float accumulated_density = 0.0;
  for(int i = 0; i < MAX_STEPS / 5; i++) {
	float t = float(i) * step_size;
	vec3 pos = ray_origin + ray_dir * t;
	float density = get_density(pos);
	if(density > 0.0f) {
	  accumulated_density += density;
	}
  }
  return accumulated_density;
}

// March the camera ray through the volume and return the final color
vec3 march_camera_ray(vec3 ray_origin, vec3 ray_dir) {
  // Start with full transparency; will be attenuated as we march through the volume
  float transparency = 1.0;

  // Final result - assume cloud color of 0 for now
  vec3 result = vec3(0.0);

  // March through the volume
  for(int i = 0; i < MAX_STEPS; i++) {
	float t = float(i) * step_size;
	vec3 pos = ray_origin + ray_dir * t;
	float density = get_density(pos);

	// If the point is visible, compute the color contribution
	if(density > 0.0) {
	  // Update attenuation of light as it travels through the volume to us along the camera ray
	  float sample_attenuation = beers(step_size, density, extinction_coefficient);
	  transparency *= sample_attenuation;

	  // Raymarch towards light to compute light contribution
	  float light_density = march_light_ray(pos, light_dir);
	  float light_attenuation = beers(light_density, step_size, extinction_coefficient);

	  // Get probability of scattering towards camera (phase function + scattering coefficient)
	  float cos_theta = dot(ray_dir, light_dir);
	  float scattering_prob = henyey_greenstein(cos_theta, g) * scattering_coefficient;

	  // Add sample to the result 
	  result += light_color * light_attenuation * scattering_prob * transparency * step_size * density;
	}

	// Stop early if transparency is too low
	if (transparency < 1e-4) {
	  break;
	}
  }

  // Return result color combined with background color 
  return background_color * transparency + result;
}

void main()
{
  // Get pixel position where y goes from -1 to 1, and x goes from -aspect to aspect
  // Note according to https://stackoverflow.com/questions/14739337/opengl-pixel-coordinate,
  // the fragment coordinates are already at the center of each pixel
  vec2 uv = gl_FragCoord.xy / resolution.xy;
  uv -= vec2(0.5f, 0.5f);
  uv *= 2.0f * vec2(float(resolution.x) / float(resolution.y), 1.0f);

  // Compute the ray direction from the camera position to the pixel position
  vec3 camera_pos = vec3(0.0f, 0.0f, -5.0f);
  float near = -1.0f;
  vec3 camera_ray_dir = normalize(vec3(uv, near) - camera_pos);

  // compute the final pixel color
  c = vec4(march_camera_ray(camera_pos, camera_ray_dir), 1.0);
}
