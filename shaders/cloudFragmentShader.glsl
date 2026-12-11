#version 150

out vec4 c;

uniform ivec2 resolution;
uniform vec3 light_direction;
uniform float g;
uniform sampler3D cloud_textures[3];

// Program controls and constants
// Note: previously had variable step size, but led to visible box edges 
// with multiple clouds due to different numbers of samples
const float DROP_THRESHOLD = 1e-3;
const float STEP_SIZE = 5e-2;
const float LIGHT_STEP_SIZE = 1e-1;

// Cloud material coefficients
const float absorption_coefficient = 5e-3;
const float scattering_coefficient = 4e-1;
const float extinction_coefficient = absorption_coefficient + scattering_coefficient;

// Light + background properties
const vec3 background_color_1 = vec3(0.506, 0.761, 0.89);
const vec3 background_color_2 = vec3(0.41, 0.69, 0.98);
const vec3 light_color = vec3(0.92, 0.84, 0.60); // Color of the light source
vec3 light_dir = normalize(light_direction); // Direction of the light source

// Math constants
// Note GLSL has no infinity constant; OpenGL 4.1+ does guarantee we get
// +/- infinity when dividing a float by zero, which is what we use here
const float PI = 3.14159265359f;
const float EPSILON = 1e-5f;
const float INF = 1.0f/0.0f;

////////////////////////////
// Basic primitives
///////////////////////////

struct Ray {
  vec3 origin;
  vec3 dir;
};

struct Box {
  vec3 min;
  vec3 max;
  int texture_index;
};

Box create_box(vec3 pos, float w, float h, float d, int texture_index) {
  vec3 half_extents = 0.5f * vec3(w, h, d);
  return Box(
	pos - half_extents, 
	pos + half_extents,
	texture_index
  );
}

struct Camera {
  vec3 pos;
  vec3 up;
  vec3 forward;
  float near;
  float img_height;
};

struct Intersection {
  float start_t;
  float end_t;
  Box box;
};

////////////////////////////
// Scene objects
///////////////////////////

// Situated in positive z, looking towards negative z
Camera cam = Camera(
  vec3(0.0f, 0.0f, 5.0f),
  vec3(0.0f, 1.0f, 0.0f),
  vec3(0.0f, 0.0f, -1.0f),
  2.0f, 1.0f
);

// Set bounding box that we're rendering for now
const float sz = 1.0f;
const int NUM_BOXES = 4;
Box boxes[NUM_BOXES] = Box[NUM_BOXES](
  create_box(vec3(0.0f, -sz * 0.1f, -sz * 0.1f), sz * 2.75f, sz * 2.0f, sz * 2.0f, 0),
  create_box(vec3(-sz * 2.25f, sz * 0.25f, -sz * 2.0f), sz * 2.5f, sz * 1.6f, sz * 1.75f, 1),
  create_box(vec3(sz * 1.75f, -sz * 0.75f, -sz * 1.5f), sz * 2.25f, sz * 1.5f, sz * 1.75f, 2),
  create_box(vec3(sz * 0.6f, sz * 0.7f, -sz * 0.5f), sz * 1.25f, sz, sz, 1)
);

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

// Returns all intersections for all objects in the scene; if the ray doesn't 
// intersect the box, then INF/INF is returned for the start/end t
Intersection[NUM_BOXES] get_box_intersections(Ray ray) {
  Intersection result[NUM_BOXES];
  for(int i = 0; i < NUM_BOXES; i++) {
	vec2 intersection = intersect_box(ray, boxes[i]);
	if(intersection[1] - intersection[0] < EPSILON) {
	  result[i] = Intersection(INF, INF, boxes[i]);
	}
	else {
	  result[i] = Intersection(intersection[0], intersection[1], boxes[i]);
	}
  }
  return result;
}

// Returns the minimum starting t and maximum ending t given a list of intersections 
// will be (-INF, INF) if there's no intersections
vec2 get_overall_intersections(Intersection intersections[NUM_BOXES]){ 
  float max_t = -INF;
  float min_t = INF;
  for(int i = 0; i < NUM_BOXES; i++){
	float start_t = intersections[i].start_t;
	float end_t = intersections[i].end_t;
	if(isinf(start_t) || isinf(end_t) || (end_t - start_t < EPSILON)) {
	  continue;
	}
	max_t = max(max_t, end_t);
	min_t = min(min_t, start_t);
  }
  return vec2(min_t, max_t);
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

// Returns the density of the volume at the given position for a particular box 
float get_density(vec3 pos, Box b) {
  // Skip anything that's not in the box
  if(!in_box(pos, b)) {
	return 0.0f;
  }

  // Map the position from 0 - 1 in terms of the box
  vec3 tex_coord = (pos - b.min) / (b.max - b.min);
  vec4 texture_sample = texture(cloud_textures[b.texture_index], tex_coord);

  // Return only the red component since this is what was mapped (grayscale
  // texture representing density); g = b = 0, and a = 1 according to 
  // https://registry.khronos.org/OpenGL-Refpages/gl4/html/glTexImage3D.xhtml
  return texture_sample.r;
}

// Overloaded function to get the density of the volume, considering all boxes 
// in the scene
float get_density(vec3 pos) {
  float result = 0.0f;
  for(int i = 0; i < NUM_BOXES; i++){
	result += get_density(pos, boxes[i]);
  }
  return result;
}

// Vertical gradient to mimic sky - from 0 to 1 (bottom to top)
// we move from lighter (background 1) -> darker (background 2)
vec3 get_background_color(float t) {
  return background_color_1 * (1.0f - t) + t * background_color_2;
}

///////////////////////////
// Marching functions
///////////////////////////

// March camera ray towards light and return accumulated density of the volume
float march_light_ray(Ray ray, Box b) {
  float accumulated_density = 0.0;

  // First get intersection with the box; we should start from t = 0 (where 
  // we are inside the box) and march until we hit the intersection t
  // If we don't intersect, we skip
  vec2 intersection = intersect_box(ray, b);
  float start_t = intersection[0];
  float end_t = intersection[1];
  if(end_t - start_t < EPSILON) {
	return 0.0f;
  }

  // March ray towards the light until we exit
  float t = start_t;
  while(t < end_t) {
	vec3 pos = ray.origin + ray.dir * t;
	float density = get_density(pos, b);
	if(density > 0.0f) {
	  accumulated_density += density;
	}
	t += LIGHT_STEP_SIZE;
  }
  return accumulated_density;
}

// Returns total density across all boxes in the scene for a given light ray
float march_all_light_rays(Ray ray) {
  float total_density = 0;
  for(int i = 0; i < NUM_BOXES; i++){
	total_density += march_light_ray(ray, boxes[i]);
  }
  return total_density;
}

// March the camera ray through the volume starting from start_t and ending at end_t, and 
// return the final color
vec3 march_camera_ray(Ray ray, float start_t, float end_t, vec3 background_color) {
  // Start with full transparency; will be attenuated as we march through the volume
  float transparency = 1.0f;

  // Final result - assume cloud color of 0 for now
  vec3 result = vec3(0.0f);

  // March through the volume
  float t = start_t;
  while(t < end_t){
	vec3 pos = ray.origin + ray.dir * t;
	float density = get_density(pos);

	// If the point is visible, compute the color contribution
	if(density > 0.0) {
	  // Update attenuation of light as it travels through the volume to us along the camera ray
	  float sample_attenuation = beers(STEP_SIZE, density, extinction_coefficient);
	  transparency *= sample_attenuation;

	  // Raymarch towards light to compute light contribution
	  float light_density = march_all_light_rays(Ray(pos, light_dir));
	  float light_attenuation = beers(LIGHT_STEP_SIZE, light_density, extinction_coefficient);

	  // Get probability of scattering towards camera (phase function + scattering coefficient)
	  float cos_theta = dot(ray.dir, light_dir);
	  float scattering_prob = henyey_greenstein(cos_theta, g) * scattering_coefficient;

	  // Add sample to the result
	  result += light_color * light_attenuation * scattering_prob * transparency * STEP_SIZE * density;
	}

	// Stop early if transparency is too low
	if (transparency < DROP_THRESHOLD) {
	  break;
	}

	// Otherwise, increment t 
	t += STEP_SIZE;
  }

  // Return result color combined with background color 
  return background_color * transparency + result;
}

// Returns the final color for a pixel, taking into consideration all boxes in the scene
vec3 march_camera_ray_all(Ray ray, vec3 background_color) {
  // Get intersections with all boxes in the scene and get min/max range we should march over
  Intersection intersections[NUM_BOXES] = get_box_intersections(ray);
  vec2 t_range = get_overall_intersections(intersections);

  // Check that the range isn't infinite - if it is, we must've not intersected
  // any boxes and we should just return the background color
  if(isinf(t_range[0]) || isinf(t_range[1])){
	return background_color;
  }

  // Otherwise, get the result of marching and combine with the background color
  return march_camera_ray(ray, t_range[0], t_range[1], background_color);
}

void main()
{
  // Compute 3D pixel position according to gl_FragCoord
  // Note according to https://registry.khronos.org/OpenGL-Refpages/gl4/html/gl_FragCoord.xhtml,
  // the fragment coordinates are already at the center of each pixel, and (0,0) defaults to
  // the bottom left pixel
  vec2 uv = gl_FragCoord.xy / resolution.xy;
  vec3 img_center = cam.pos + cam.forward * cam.near;
  vec3 right = cross(cam.forward, cam.up);
  float pixel_size = cam.img_height / resolution.y;
  vec3 pixel = (
	img_center +
	(uv.x - 0.5f) * resolution.x * pixel_size * right +
	(uv.y - 0.5f) * resolution.y * pixel_size * cam.up
  );

  // Compute the ray direction from the camera position to the pixel position
  // and get color
  vec3 background_color = get_background_color(gl_FragCoord.y / resolution.y);
  Ray camera_ray = Ray(cam.pos, normalize(pixel - cam.pos));
  vec3 col = march_camera_ray_all(camera_ray, background_color);
  c = vec4(col, 1.0);
}
