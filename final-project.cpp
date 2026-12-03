#include "openGLHeader.h"
#include "glutHeader.h"
#include "openGLMatrix.h"
#include "imageIO.h"
#include "pipelineProgram.h"
#include "vbo.h"
#include "vao.h"

#include <iostream>
#include <sstream>
#include <fstream>
#include <cstring>
#include <vector>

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

/////////////////////////////////////////
// Interaction state
/////////////////////////////////////////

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

/////////////////////////////////////////
// Program objects
/////////////////////////////////////////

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
const int NUM_PROGRAMS = 3;
Program programs[NUM_PROGRAMS]; // 0: cloud, 1: rainbow, 2: aurora
int programIndex = 0;

// Texture-related information; maintain a global counter to ensure
// different counters are bound to different slots
struct Texture {
  unsigned int handle;
  unsigned int slot;
  GLenum gl_slot;
};
unsigned int cur_texture_slot = 0;

// Cloud program specific state
float g = 0.80f;
std::vector<Texture> cloudTextures;
int* cloudTextureSlots = nullptr;

// Aurora parameters (angles in degrees; converted to radians when uploaded)
float cameraFovY = 70.0f; // vertical field of view
float cameraPitch = 20.0f; // how far the camera looks up; up/down arrow keys change it
float cameraYaw = 0.0f; // how far the camera turns left; left/right arrow keys change it
float auroraExposure = 0.8f; // overall brightness; '+' and '-' change it

// For transformations - may remove later if unused
OpenGLMatrix matrix; 

/////////////////////////////////////////
// Interaction functions - taken from HW1
/////////////////////////////////////////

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
      programIndex = (programIndex + 1) % NUM_PROGRAMS; // toggle between programs
    break;

    case 'x':
      // Take a screenshot.
      saveScreenshot("screenshot.jpg");
    break;

    case '+':
    case '=':
      if (programIndex == 2) {
        auroraExposure *= 1.25f;
        cout << "Exposure: " << auroraExposure << endl;
      }
      else if (programIndex == 0) {
        g += 0.05f;
        g = min(g, 1.0f);
        cout << "g = " << g << endl;
      }
    break;

    case '-':
      if (programIndex == 2) {
        auroraExposure /= 1.25f;
        cout << "Exposure: " << auroraExposure << endl;
      }
      else if (programIndex == 0) {
        g -= 0.05f;
        g = max(g, -1.0f);
        cout << "g = " << g << endl;
      }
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

/////////////////////////////////////////
// Helper functions for texture
/////////////////////////////////////////

// Reads `size` bytes from the given texture file and puts it into a buffer
unsigned char* readTextureFile(const char* texturePath, size_t size) {
  unsigned char* pixels = new unsigned char[size];
  std::ifstream f(texturePath, std::ios::binary);
  f.read(reinterpret_cast<char*>(pixels), size);
  f.close();
  std::cout << "Successfully read 3D texture file " << texturePath << "\n";
  return pixels;
}

// Helper to assign a new texture to a slot by checking if there's a slot available, and if so,
// assigning it and updating the global variaable accordingly; returns true on success, false otherwise
bool assignNewTextureToSlot(Texture& t) {
  // Check that we're under the maximum for the number of fragment shader textures
  int maxFragmentSlots;
  glGetIntegerv(GL_MAX_TEXTURE_IMAGE_UNITS, &maxFragmentSlots);
  if (cur_texture_slot > maxFragmentSlots) {
    return false;
  }

  // Update t's state to be the current slot, then update the global slot
  t.gl_slot = GL_TEXTURE0 + cur_texture_slot;
  t.slot = cur_texture_slot;
  cur_texture_slot++;
  return true;
}

// Reads a given texture file and initializes a 3D texture; assumes t is pretty much uninitialized and will give it
// the texture handle and bind it to a given texture slot
void initTexture3D(const char* texturePath, unsigned int width, unsigned int height, unsigned int depth, Texture& t) {
  // Assign t to a particular slot
  bool couldAssign = assignNewTextureToSlot(t);
  if (!couldAssign) {
    std::cout << "Not enough texture slots to assign new texture\n";
    return;
  }
  else {
    std::cout << "Assigned texture " << texturePath << " to slot " << t.slot << "\n";
  }

  // Assumes the data stored at texturePath is a bunch of bytes that can be loaded in directly as an array
  size_t num_pixels = width * height * depth;
  unsigned char* pixels = readTextureFile(texturePath, num_pixels);

  // Bind and initialize the texture
  // See https://registry.khronos.org/OpenGL-Refpages/gl4/html/glTexImage3D.xhtml
  // Since the format is GL_RED, interpret each element as an individual red component, converted to floating point
  // Note: texture's (0, 0) begins at the bottom left corner, moves left -> right first, then bottom -> up
  glGenTextures(1, &t.handle);
  glActiveTexture(t.gl_slot);
  glBindTexture(GL_TEXTURE_3D, t.handle);
  glTexImage3D(GL_TEXTURE_3D, 0, GL_RED, width, height, depth, 0, GL_RED, GL_UNSIGNED_BYTE, pixels);

  // Set the texture parameters - note: do not use GL_LINEAR_MIPMAP_LINEAR on these filters
  // to avoid random pixels showing up where they shouldn't in the shader (as they are interpolated 
  // from the lower resolution mipmap)
  glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_R, GL_CLAMP_TO_EDGE);

  // Free pixels as they're no longer needed
  delete pixels;
}

// Reads in a texture file (each line is <texture> <width> <height> <depth> in that order)
// and initializes all textures, adding them to the given array of textures
void parseTextureFile(const char* textureFile, std::vector<Texture>& textures) {
  std::ifstream f(textureFile);
  std::stringstream line_ss;
  std::string line;
  while (std::getline(f, line)) {
    // Retrieve relevant info from the line
    line_ss.str(line);
    line_ss.clear();
    std::string fileName;
    int width, height, depth;
    line_ss >> fileName >> width >> height >> depth;

    // Initialize the texture and add it to the array
    Texture t;
    initTexture3D(fileName.data(), width, height, depth, t);
    textures.emplace_back(t);
  } 
}

/////////////////////////////////////////
// Main rendering functions
/////////////////////////////////////////

// Upload the shader's uniforms. The program must be bound first,
// because glUniform* always writes to the currently bound program.
void setAuroraUniforms(Program& auroraProgram)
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
  auroraProgram.pipelineProgram->SetUniformVariableMatrix4fv("cameraRotation", GL_FALSE, cameraRotation);

  auroraProgram.pipelineProgram->SetUniformVariablef("fovY", cameraFovY * degreesToRadians);
  // Ask GLUT for the current size, so the aspect ratio stays right after a resize.
  float aspect = 1.0f * glutGet(GLUT_WINDOW_WIDTH) / glutGet(GLUT_WINDOW_HEIGHT);
  auroraProgram.pipelineProgram->SetUniformVariablef("aspect", aspect);
  auroraProgram.pipelineProgram->SetUniformVariablef("exposure", auroraExposure);
}

void displayFunc()
{
  // This function performs the actual rendering.

  // First, clear the screen.
  glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

  // Choose the correct program to render
  Program* program = &programs[programIndex];

  // The shader must be active before setting its uniforms.
  program->pipelineProgram->Bind();
  
  // Pass in extra information for the cloud program
  if (programIndex == 0)
  {
    // Pass resolution in (for fragment shader)
    int resolution[] = { windowWidth, windowHeight };
    program->pipelineProgram->SetUniformVariable2iv("resolution", resolution);

    // Load volume textures (passing in the slots that they're bound to)
    program->pipelineProgram->SetUniformVariable1iv("cloud_textures", cloudTextures.size(), cloudTextureSlots);

    // Pass in additional parameters (e.g. Henyey-Greenstein parameter for clouds)
	program->pipelineProgram->SetUniformVariablef("g", g);
	float light_dir[] = { 
      float(mousePos[0]) / float(windowWidth) - 0.5f, 
      -float(mousePos[1]) / float(windowHeight) + 0.5f, 
      -1.0f 
    };
    program->pipelineProgram->SetUniformVariable3fv("light_direction", light_dir);
  }

  // Send the window resolution to the rainbow shader.
  else if (programIndex == 1)
  {
      GLint resolutionLocation =
          program->pipelineProgram->GetUniformVariableHandle("resolution");

      glUniform2i(resolutionLocation, windowWidth, windowHeight);
  }

  // Render aurora
  else if (programIndex == 2)
  {
	setAuroraUniforms(*program);
  }

  // Render everything.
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

  // Initialize the cloud textures and construct array of slots to use when rendering
  parseTextureFile(argv[1], cloudTextures);
  cloudTextureSlots = new int[cloudTextures.size()];
  for (size_t i = 0; i < cloudTextures.size(); i++) {
    cloudTextureSlots[i] = cloudTextures[i].slot;
  }

  // Create the three programs
  initProgram("cloudVertexShader.glsl", "cloudFragmentShader.glsl", programs[0]);
  initProgram("rainbowVertexShader.glsl", "rainbowFragmentShader.glsl", programs[1]);
  initProgram("auroraVertexShader.glsl", "auroraFragmentShader.glsl", programs[2]);

  // Check for any OpenGL errors.
  std::cout << "GL error status is: " << glGetError() << std::endl;
}

int main(int argc, char *argv[])
{
  // Argument check
  if (argc < 2) {
    std::cout << "Not enough arguments; usage:\n";
    std::cout << "./final-project <texture-file-path>\n";
    exit(1);
  }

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

  // Technically would need to deallocate the cloud textures once done
  if (cloudTextureSlots) {
    delete [] cloudTextureSlots;
  }
}

