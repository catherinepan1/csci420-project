#version 150

out vec4 c;

uniform ivec2 resolution;

void main()
{
  // compute the final pixel color
  c = vec4(0.0f, 0.0f, 1.0f, 1.0f); // blue
}

