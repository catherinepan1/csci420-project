// Inspired by
// Toni Sagrista's "Rendering aurorae and nebulae" (2024)

#include "openGLHeader.h"
#include "glutHeader.h"
#include "openGLMatrix.h"
#include "imageIO.h"
#include "pipelineProgram.h"
#include "vbo.h"
#include "vao.h"

#include <iostream>
#include <cstring>
#include <cmath>

#if defined(WIN32) || defined(_WIN32)
  #ifdef _DEBUG
    #pragma comment(lib, "glew32d.lib")
  #else
    #pragma comment(lib, "glew32.lib")
  #endif
#endif

#if defined(WIN32) || defined(_WIN32)
  char shaderBasePath[1024] = SHADER_BASE_PATH;
#else
  char shaderBasePath[1024] = "./shaders";
#endif

using namespace std;

// Width and height of the OpenGL window, in pixels
int windowWidth = 1280;
int windowHeight = 720;
char windowTitle[512] = "CSCI 420 Final Project - Aurora";

// OpenGL handles for the pipeline program, VBO, and VAO
PipelineProgram * pipelineProgram = nullptr;
VBO * vboQuad = nullptr;
VAO * vaoQuad = nullptr;

// Used only to build the camera rotation matrix
OpenGLMatrix matrix;

// Aurora parameters (angles in degrees; converted to radians when uploaded)
float cameraFovY = 70.0f; // vertical field of view
float cameraPitch = 20.0f; // how far the camera looks up; up/down arrow keys change it
float cameraYaw = 0.0f; // how far the camera turns left; left/right arrow keys change it
float auroraExposure = 0.8f; // overall brightness; '+' and '-' change it

// Write a screenshot to the specified filename.
void saveScreenshot(const char * filename)
{
  unsigned char * screenshotData = new unsigned char[windowWidth * windowHeight * 3];
  glReadPixels(0, 0, windowWidth, windowHeight, GL_RGB, GL_UNSIGNED_BYTE, screenshotData);

  ImageIO screenshotImg(windowWidth, windowHeight, 3, screenshotData);

  if (screenshotImg.save(filename, ImageIO::FORMAT_JPEG) == ImageIO::OK)
    cout << "File " << filename << " saved successfully." << endl;
  else cout << "Failed to save file " << filename << '.' << endl;

  delete [] screenshotData;
}

void idleFunc()
{
  // Notify GLUT that it should call displayFunc.
  glutPostRedisplay();
}

void reshapeFunc(int w, int h)
{
  glViewport(0, 0, w, h);
}

void keyboardFunc(unsigned char key, int x, int y)
{
  switch (key)
  {
    case 27: // ESC key
      exit(0); // exit the program
    break;

    case '+':
    case '=':
      auroraExposure *= 1.25f;
      cout << "Exposure: " << auroraExposure << endl;
    break;

    case '-':
      auroraExposure /= 1.25f;
      cout << "Exposure: " << auroraExposure << endl;
    break;

    case 'x':
      // Take a screenshot.
      saveScreenshot("screenshot.jpg");
    break;
  }
}

void specialKeyFunc(int key, int x, int y)
{
  // Arrow keys turn the camera.
  switch (key)
  {
    case GLUT_KEY_UP:
      cameraPitch = fminf(cameraPitch + 2.0f, 85.0f);
    break;

    case GLUT_KEY_DOWN:
      cameraPitch = fmaxf(cameraPitch - 2.0f, -20.0f);
    break;

    case GLUT_KEY_LEFT:
      cameraYaw += 3.0f;
    break;

    case GLUT_KEY_RIGHT:
      cameraYaw -= 3.0f;
    break;
  }
}

// Upload the shader's uniforms. The program must be bound first,
// because glUniform* always writes to the currently bound program.
void setUniforms()
{
  const float degreesToRadians = 3.14159265f / 180.0f;

  // Camera orientation: turn around the vertical axis (yaw), then tilt up
  // around the camera's own x-axis (pitch). The shader rotates each
  // fragment's view ray with this matrix.
  matrix.SetMatrixMode(OpenGLMatrix::ModelView);
  matrix.LoadIdentity();
  matrix.Rotate(cameraYaw, 0.0f, 1.0f, 0.0f);
  matrix.Rotate(cameraPitch, 1.0f, 0.0f, 0.0f);
  float cameraRotation[16];
  matrix.GetMatrix(cameraRotation);
  pipelineProgram->SetUniformVariableMatrix4fv("cameraRotation", GL_FALSE, cameraRotation);

  pipelineProgram->SetUniformVariablef("fovY", cameraFovY * degreesToRadians);
  // Ask GLUT for the current size, so the aspect ratio stays right after a resize.
  float aspect = 1.0f * glutGet(GLUT_WINDOW_WIDTH) / glutGet(GLUT_WINDOW_HEIGHT);
  pipelineProgram->SetUniformVariablef("aspect", aspect);

  pipelineProgram->SetUniformVariablef("exposure", auroraExposure);
}

void displayFunc()
{
  // This function performs the actual rendering.

  // First, clear the screen.
  glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

  // Bind before setting uniforms: glUniform* writes to the currently bound program
  pipelineProgram->Bind();
  setUniforms();

  // Draw the full-screen quad (two triangles); the fragment shader does the rest
  vaoQuad->Bind();
  glDrawArrays(GL_TRIANGLES, 0, vboQuad->GetNumVertices());

  // Swap the double-buffers.
  glutSwapBuffers();
}

void initScene(int argc, char *argv[])
{
  // Set the background color.
  glClearColor(0.0f, 0.0f, 0.0f, 1.0f); // Black color.

  pipelineProgram = new PipelineProgram();
  if (pipelineProgram->BuildShadersFromFiles(shaderBasePath, "auroraVertexShader.glsl", "auroraFragmentShader.glsl") != 0)
  {
    cout << "Failed to build the pipeline program." << endl;
    throw 1;
  }
  cout << "Successfully built the pipeline program." << endl;
  pipelineProgram->Bind();

  // Create a full-screen quad (two triangles) covering NDC (-1, -1) to (1, 1)
  float positions[] = {
    -1.0f, -1.0f, 0.0f, // first triangle
     1.0f, -1.0f, 0.0f,
     1.0f,  1.0f, 0.0f,
    -1.0f, -1.0f, 0.0f, // second triangle
     1.0f,  1.0f, 0.0f,
    -1.0f,  1.0f, 0.0f
  };
  vboQuad = new VBO(6, 3, positions, GL_STATIC_DRAW);

  // Create VAO and connect the VBO to the shader's "position" attribute
  vaoQuad = new VAO();
  vaoQuad->ConnectPipelineProgramAndVBOAndShaderVariable(pipelineProgram, vboQuad, "position");

  // Check for any OpenGL errors.
  std::cout << "GL error status is: " << glGetError() << std::endl;
}

int main(int argc, char *argv[])
{
  cout << "Initializing GLUT..." << endl;
  glutInit(&argc,argv);

  cout << "Initializing OpenGL..." << endl;

  #ifdef __APPLE__
    glutInitDisplayMode(GLUT_3_2_CORE_PROFILE | GLUT_DOUBLE | GLUT_RGB | GLUT_DEPTH | GLUT_STENCIL);
  #else
    glutInitDisplayMode(GLUT_DOUBLE | GLUT_RGB | GLUT_DEPTH | GLUT_STENCIL);
  #endif

  glutInitWindowSize(windowWidth, windowHeight);
  glutInitWindowPosition(0, 0);
  glutCreateWindow(windowTitle);

  cout << "OpenGL Version: " << glGetString(GL_VERSION) << endl;
  cout << "OpenGL Renderer: " << glGetString(GL_RENDERER) << endl;
  cout << "Shading Language Version: " << glGetString(GL_SHADING_LANGUAGE_VERSION) << endl;

  #ifdef __APPLE__
    // This is needed on recent Mac OS X versions to correctly display the window.
    glutReshapeWindow(windowWidth - 1, windowHeight - 1);
  #endif

  // Tells GLUT to use a particular display function to redraw.
  glutDisplayFunc(displayFunc);
  // Keep redrawing so camera and brightness changes show up right away.
  glutIdleFunc(idleFunc);
  // callback for resizing the window
  glutReshapeFunc(reshapeFunc);
  // callback for pressing the keys on the keyboard
  glutKeyboardFunc(keyboardFunc);
  // callback for the arrow keys (they are "special" keys in GLUT)
  glutSpecialFunc(specialKeyFunc);

  // init glew
  #ifdef __APPLE__
    // nothing is needed on Apple
  #else
    // Windows, Linux
    GLint result = glewInit();
    if (result != GLEW_OK)
    {
      cout << "error: " << glewGetErrorString(result) << endl;
      exit(EXIT_FAILURE);
    }
  #endif

  // Perform the initialization.
  initScene(argc, argv);

  // Sink forever into the GLUT loop.
  glutMainLoop();
}
