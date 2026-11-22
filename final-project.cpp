#include "openGLHeader.h"
#include "glutHeader.h"
#include "openGLMatrix.h"
#include "imageIO.h"
#include "pipelineProgram.h"
#include "vbo.h"
#include "vao.h"

#include <iostream>
#include <cstring>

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

int mousePos[2]; // x,y screen coordinates of the current mouse position

int leftMouseButton = 0; // 1 if pressed, 0 if not 
int middleMouseButton = 0; // 1 if pressed, 0 if not
int rightMouseButton = 0; // 1 if pressed, 0 if not

typedef enum { ROTATE, TRANSLATE, SCALE } CONTROL_STATE;
CONTROL_STATE controlState = ROTATE;

// Transformations of the terrain.
float terrainRotate[3] = { 0.0f, 0.0f, 0.0f }; 
// terrainRotate[0] gives the rotation around x-axis (in degrees)
// terrainRotate[1] gives the rotation around y-axis (in degrees)
// terrainRotate[2] gives the rotation around z-axis (in degrees)
float terrainTranslate[3] = { 0.0f, 0.0f, 0.0f };
float terrainScale[3] = { 1.0f, 1.0f, 1.0f };

// Width and height of the OpenGL window, in pixels.
int windowWidth = 1280;
int windowHeight = 720;
char windowTitle[512] = "CSCI 420 Final Project";

// Variables to hold OpenGL handles for a pipeline program, VBO, and VAO
struct Program {
  PipelineProgram* pipelineProgram;
  VBO* vbo;
  VAO* vao;
  Program() : pipelineProgram(nullptr), vbo(nullptr), vao(nullptr) {}
  ~Program() {
	delete pipelineProgram;
	delete vbo;
	delete vao;
  }
  void Render() {
	pipelineProgram->Bind();
	vao->Bind();
	glDrawArrays(GL_TRIANGLES, 0, vbo->GetNumVertices());
  }

};
Program cloudProgram;
Program rainbowProgram;
bool showingCloud = true; // true: show cloud, false: show rainbow

float g = 0.7f;

// For transformations - may remove later if unused
OpenGLMatrix matrix; 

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
  // Do some stuff... 
  // For example, here, you can save the screenshots to disk (to make the animation).

  // Notify GLUT that it should call displayFunc.
  glutPostRedisplay();
}

void reshapeFunc(int w, int h)
{
  glViewport(0, 0, w, h);

  // When the window has been resized, we need to re-set our projection matrix.
  matrix.SetMatrixMode(OpenGLMatrix::Projection);
  matrix.LoadIdentity();
  // You need to be careful about setting the zNear and zFar. 
  // Anything closer than zNear, or further than zFar, will be culled.
  const float zNear = 0.1f;
  const float zFar = 10000.0f;
  const float humanFieldOfView = 60.0f;
  matrix.Perspective(humanFieldOfView, 1.0f * w / h, zNear, zFar);
}

void mouseMotionDragFunc(int x, int y)
{
  // Mouse has moved, and one of the mouse buttons is pressed (dragging).

  // the change in mouse position since the last invocation of this function
  int mousePosDelta[2] = { x - mousePos[0], y - mousePos[1] };

  switch (controlState)
  {
    // translate the terrain
    case TRANSLATE:
      if (leftMouseButton)
      {
        // control x,y translation via the left mouse button
        terrainTranslate[0] += mousePosDelta[0] * 0.01f;
        terrainTranslate[1] -= mousePosDelta[1] * 0.01f;
      }
      if (middleMouseButton)
      {
        // control z translation via the middle mouse button
        terrainTranslate[2] += mousePosDelta[1] * 0.01f;
      }
      break;

    // rotate the terrain
    case ROTATE:
      if (leftMouseButton)
      {
        // control x,y rotation via the left mouse button
        terrainRotate[0] += mousePosDelta[1];
        terrainRotate[1] += mousePosDelta[0];
      }
      if (middleMouseButton)
      {
        // control z rotation via the middle mouse button
        terrainRotate[2] += mousePosDelta[1];
      }
      break;

    // scale the terrain
    case SCALE:
      if (leftMouseButton)
      {
        // control x,y scaling via the left mouse button
        terrainScale[0] *= 1.0f + mousePosDelta[0] * 0.01f;
        terrainScale[1] *= 1.0f - mousePosDelta[1] * 0.01f;
      }
      if (middleMouseButton)
      {
        // control z scaling via the middle mouse button
        terrainScale[2] *= 1.0f - mousePosDelta[1] * 0.01f;
      }
      break;
  }

  // store the new mouse position
  mousePos[0] = x;
  mousePos[1] = y;
}

void mouseMotionFunc(int x, int y)
{
  // Mouse has moved.
  // Store the new mouse position.
  mousePos[0] = x;
  mousePos[1] = y;
}

void mouseButtonFunc(int button, int state, int x, int y)
{
  // A mouse button has has been pressed or depressed.

  // Keep track of the mouse button state, in leftMouseButton, middleMouseButton, rightMouseButton variables.
  switch (button)
  {
    case GLUT_LEFT_BUTTON:
      leftMouseButton = (state == GLUT_DOWN);
    break;

    case GLUT_MIDDLE_BUTTON:
      middleMouseButton = (state == GLUT_DOWN);
    break;

    case GLUT_RIGHT_BUTTON:
      rightMouseButton = (state == GLUT_DOWN);
    break;
  }

  // Keep track of whether CTRL and SHIFT keys are pressed.
  switch (glutGetModifiers())
  {
    case GLUT_ACTIVE_CTRL:
      controlState = TRANSLATE;
    break;

    case GLUT_ACTIVE_SHIFT:
      controlState = SCALE;
    break;

    // If CTRL and SHIFT are not pressed, we are in rotate mode.
    default:
      controlState = ROTATE;
    break;
  }

  // Store the new mouse position.
  mousePos[0] = x;
  mousePos[1] = y;
}

void keyboardFunc(unsigned char key, int x, int y)
{
  switch (key)
  {
    case 27: // ESC key
      exit(0); // exit the program
    break;

    case ' ':
	  showingCloud = !showingCloud; // toggle between cloud and rainbow
    break;

    case 'x':
      // Take a screenshot.
      saveScreenshot("screenshot.jpg");
    break;

    case '+':
      g += 0.05f;
      g = min(g, 1.0f);
	  cout << "g = " << g << endl;
    break;
	case '-':
	  g -= 0.05f;
      g = max(g, -1.0f);
      cout << "g = " << g << endl;
	 break;
  }
}

void displayFunc()
{
  // This function performs the actual rendering.

  // First, clear the screen.
  glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

  //// Set up the camera position, focus point, and the up vector.
  //matrix.SetMatrixMode(OpenGLMatrix::ModelView);
  //matrix.LoadIdentity();
  //matrix.LookAt(0.0, 0.0, 5.0,
  //              0.0, 0.0, 0.0,
  //              0.0, 1.0, 0.0);

  //// In here, you can do additional modeling on the object, such as performing translations, rotations and scales.
  //// ...

  //// Read the current modelview and projection matrices from our helper class.
  //// The matrices are only read here; nothing is actually communicated to OpenGL yet.
  //float modelViewMatrix[16];
  //matrix.SetMatrixMode(OpenGLMatrix::ModelView);
  //matrix.GetMatrix(modelViewMatrix);

  //float projectionMatrix[16];
  //matrix.SetMatrixMode(OpenGLMatrix::Projection);
  //matrix.GetMatrix(projectionMatrix);

  //// Upload the modelview and projection matrices to the GPU. Note that these are "uniform" variables.
  //// Important: these matrices must be uploaded to *all* pipeline programs used.
  //// In hw1, there is only one pipeline program, but in hw2 there will be several of them.
  //// In such a case, you must separately upload to *each* pipeline program.
  //// Important: do not make a typo in the variable name below; otherwise, the program will malfunction.
  //pipelineProgram->SetUniformVariableMatrix4fv("modelViewMatrix", GL_FALSE, modelViewMatrix);
  //pipelineProgram->SetUniformVariableMatrix4fv("projectionMatrix", GL_FALSE, projectionMatrix);

  // Get current program
  Program* program = showingCloud ? &cloudProgram : &rainbowProgram;

  // Pass resolution in (for fragment shader)
  int resolution[] = { windowWidth, windowHeight };
  program->pipelineProgram->SetUniformVariable2iv("resolution", resolution);
  
  if (showingCloud) {
	program->pipelineProgram->SetUniformVariablef("g", g); // Henyey-Greenstein parameter for clouds
	float light_dir[] = { 
      float(mousePos[0]) / float(windowWidth) - 0.5f, 
      float(mousePos[1]) / float(windowHeight) - 0.5f, 
      -1.0f 
    }; // Direction of the light
    program->pipelineProgram->SetUniformVariable3fv("light_direction", light_dir);
  }

  // Render everything
  program->Render();

  // Swap the double-buffers.
  glutSwapBuffers();
}

void initProgram(const char* vertexShader, const char* fragmentShader, Program& p)
{
  p.pipelineProgram = new PipelineProgram();
  if (p.pipelineProgram->BuildShadersFromFiles(shaderBasePath, vertexShader, fragmentShader) != 0)
  {
	cout << "Failed to build the pipeline program." << endl;
	throw 1;
  }
  cout << "Successfully built the pipeline program." << endl;
  p.pipelineProgram->Bind();

  // Create a single triangle that will cover the screen (coordinates (-1, -1) to (1, 1))
  float positions[] = {
	-1.0f, -1.0f, 0.0f,
	-1.0f, 3.0f, 0.0f,
	3.0f, -1.0f, 0.0f
  };
  p.vbo = new VBO(3, 3, positions, GL_STATIC_DRAW);

  // Create VAO and bind
  p.vao = new VAO();
  p.vao->ConnectPipelineProgramAndVBOAndShaderVariable(p.pipelineProgram, p.vbo, "position");
}

void initScene(int argc, char *argv[])
{
  // Set the background color.
  glClearColor(0.0f, 0.0f, 0.0f, 1.0f); // Black color.

  // Enable z-buffering (i.e., hidden surface removal using the z-buffer algorithm).
  glEnable(GL_DEPTH_TEST);

  // Create the two programs
  initProgram("cloudVertexShader.glsl", "cloudFragmentShader.glsl", cloudProgram);
  initProgram("rainbowVertexShader.glsl", "rainbowFragmentShader.glsl", rainbowProgram);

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
  // Perform animation inside idleFunc.
  glutIdleFunc(idleFunc);
  // callback for mouse drags
  glutMotionFunc(mouseMotionDragFunc);
  // callback for idle mouse movement
  glutPassiveMotionFunc(mouseMotionFunc);
  // callback for mouse button changes
  glutMouseFunc(mouseButtonFunc);
  // callback for resizing the window
  glutReshapeFunc(reshapeFunc);
  // callback for pressing the keys on the keyboard
  glutKeyboardFunc(keyboardFunc);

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

