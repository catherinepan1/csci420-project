#version 150

in vec3 position;

void main()
{
  // Do not apply transformation matrices to the position of the vertices 
  // so we draw a full-screen triangle each time
  gl_Position = vec4(position, 1.0f);
}

