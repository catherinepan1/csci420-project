#version 150

out vec4 c;

uniform ivec2 resolution;
uniform vec3 light_direction;
uniform float g;

// Program controls and constants
const int NUM_RAY_STEPS = 50;
const int NUM_LIGHT_STEPS = 20;

// Cloud material coefficients
const float absorption_coefficient = 0.05f;
const float scattering_coefficient = 0.3f;
const float extinction_coefficient = absorption_coefficient + scattering_coefficient;

// Light + background properties
const vec3 background_color = vec3(0.506, 0.761, 0.89); // Background color 
const vec3 light_color = vec3(1.0, 1.0, 1.0); // Color of the light source
vec3 light_dir = normalize(light_direction); // Direction of the light source

// Math constants
// Note GLSL has no infinity constant; OpenGL 4.1+ does guarantee we get
// +/- infinity when dividing a float by zero, which is what we use here
const float PI = 3.14159265359f;
const float EPSILON = 1e-5f;
const float INF = 1.0f/0.0f;

////////////////////////////
// Basic primitives (box, ray)
///////////////////////////

struct Ray {
  vec3 origin;
  vec3 dir;
};

struct Box {
  vec3 min;
  vec3 max;
};

// Set bounding box that we're rendering for now
const float sz = 0.7f;
Box b = Box(vec3(-sz, -sz, -sz), vec3(sz, sz, sz));

///////////////////////////
// Geometry helpers
///////////////////////////

// Helper function for box intersection to test for range of ts for which the ray will be inside the box 
// for a particular dimension; will return a range of (-INF, -INF) or (+INF, +INF) if not intersecting
// Based off of https://www.scratchapixel.com/lessons/3d-basic-rendering/minimal-ray-tracer-rendering-simple-shapes//ray-box-intersection.html
// and class slides on AABB intersection
vec2 intersect_box_dimension(Ray ray, Box box, int dim) {
  // Note: there's no explicit 0 check, since when the ray is +/- 0, either the ray origin's
  // is in the box's  range (box.min - ray.origin <= 0 and box.max - ray.origin >= 0)
  // and we get tminx = -INF and tmaxx = INF, OR the ray's origin x is outside the box (< min or > max,
  // in which case we get -INF or +INF for both, leading to 0 possible values in the t range)

  // Note 2: we must use the inverse of the ray's direction to catch the edge case where ray.dir in this 
  // dimension = -0, which is considered equal to 0, which would cause the first if block to execute, 
  // causing tminx to be +INF (box.min - ray.origin < 0, and ray.dir < 0 --> +INF) and tmaxx to be -INF
  // By comparing the inverse instead, when the direction is -0, we get -INF for the inverse --> else block
  // executes, as intended
  float inv = 1.0f / ray.dir[dim];
  if (inv >= 0.0f) {
	// If going in the positive direction, we hit the min plane first
  	return vec2(
	  (box.min[dim] - ray.origin[dim]) * inv,
	  (box.max[dim] - ray.origin[dim]) * inv
	);
  }
  else {
	// If going in the negative direction, we hit the max plane first instead
	return vec2(
	  (box.max[dim] - ray.origin[dim]) * inv,
	  (box.min[dim] - ray.origin[dim]) * inv
	);
  }
}

// Returns the min/max range of t values along the ray that could intersect the box; intersection
// is indicated by [mint, maxt] being a valid range with at least one value in it
vec2 intersect_box(Ray ray, Box box) {
  // Check range of ts for intersection with the other directions
  vec2 tx = intersect_box_dimension(ray, box, 0);
  vec2 ty = intersect_box_dimension(ray, box, 1);
  vec2 tz = intersect_box_dimension(ray, box, 2);

  // Get mins of all maxs and maxs of all the mins
  float mint = max(tx.x, max(ty.x, tz.x));
  float maxt = min(tx.y, min(ty.y, tz.y));
  return vec2(mint, maxt);
}

// Returns whether point is inside box
bool in_box(vec3 pos, Box box) {
  return (
	pos.x >= box.min.x && pos.x <= box.max.x &&
	pos.y >= box.min.y && pos.y <= box.max.y &&
	pos.z >= box.min.z && pos.z <= box.max.x
  );
}

///////////////////////////
// Math and other helpers
///////////////////////////

// Helper to compute Beer's law attenuation
float beers(float distance, float density, float attenuation) {
  return exp(-distance * density * attenuation);
}

// Helper to compute Henyey-Greenstein phase function for scattering
float henyey_greenstein(float cos_theta, float g) {
  float numerator = 1.0f - g * g;
  float denominator = pow(1.0f + g * g - 2.0f * g * cos_theta, 1.5f);
  return (1.0f / (4.0f * PI)) * (numerator / denominator);
}

float get_density(vec3 pos) {
  // Compute the density of the volume at the given position
  // Placeholder - I'm just rendering a constant density cube
  if(in_box(pos, b)) {
	return 1.0f;
  }
  return 0.0f;
}

///////////////////////////
// Marching functions
///////////////////////////

// March camera ray towards light and return accumulated density of the volume
float march_light_ray(Ray ray) {
  float accumulated_density = 0.0;

  // First get intersection with the box; we should start from t = 0 (where 
  // we are inside the box) and march until we hit the intersection t
  vec2 intersection = intersect_box(ray, b);
  float end_t = intersection[1];
  float step_size = end_t / float(NUM_LIGHT_STEPS);

  // March ray for set number of steps towards the light
  for(int i = 0; i < NUM_LIGHT_STEPS; i++) {
	float t = float(i) * step_size;
	vec3 pos = ray.origin + ray.dir * t;
	float density = get_density(pos);
	if(density > 0.0f) {
	  accumulated_density += density;
	}
  }
  return accumulated_density;
}

// March the camera ray through the volume and return the final color
vec3 march_camera_ray(Ray ray) {
  // Start with full transparency; will be attenuated as we march through the volume
  float transparency = 1.0;

  // Final result - assume cloud color of 0 for now
  vec3 result = vec3(0.0);

  // Get intersection with box; if no intersection, skip the marching process
  // also clamp start to 0 (we don't want to consider stuff behind the camera)
  vec2 intersection = intersect_box(ray, b);
  float start_t = max(intersection[0], 0);
  float end_t = intersection[1];
  if (end_t - start_t < EPSILON) {
	return background_color;
  }

  // March through the volume
  float step_size = (end_t - start_t) / float(NUM_RAY_STEPS);
  for(int i = 0; i < NUM_RAY_STEPS; i++) {
	float t = start_t + float(i) * step_size;
	vec3 pos = ray.origin + ray.dir * t;
	float density = get_density(pos);

	// If the point is visible, compute the color contribution
	if(density > 0.0) {
	  // Update attenuation of light as it travels through the volume to us along the camera ray
	  float sample_attenuation = beers(step_size, density, extinction_coefficient);
	  transparency *= sample_attenuation;

	  // Raymarch towards light to compute light contribution
	  float light_density = march_light_ray(Ray(pos, light_dir));
	  float light_attenuation = beers(light_density, step_size, extinction_coefficient);

	  // Get probability of scattering towards camera (phase function + scattering coefficient)
	  float cos_theta = dot(ray.dir, light_dir);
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
  Ray camera_ray = Ray(camera_pos, camera_ray_dir);

  // compute the final pixel color
  c = vec4(march_camera_ray(camera_ray), 1.0);
}
