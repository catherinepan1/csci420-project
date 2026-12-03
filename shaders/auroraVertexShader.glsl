#version 150

in vec3 position;

// Normalized device coordinates of this vertex (-1..1), interpolated for each fragment
out vec2 ndc;

void main()
{
  // Do not apply transformation matrices to the position of the vertices
  // so we draw a full-screen quad each time
  ndc = position.xy;
  gl_Position = vec4(position, 1.0f);
}
