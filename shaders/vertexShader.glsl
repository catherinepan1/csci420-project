#version 150

in vec3 position;
out vec4 col;

void main()
{
  // Do not apply transformation matrices to the position of the vertices 
  // so we draw a full-screen triangle each time
  gl_Position = vec4(position, 1.0f);
  col = vec4(1.0f, 0.0f, 0.0f, 1.0f); // Set the color to red
}

