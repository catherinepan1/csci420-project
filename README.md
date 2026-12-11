# CSCI 420 Final Project

Group members: Alyssa Noelle Garcia, Bona Suh, Catherine Pan, Violet Rose Wang

This project renders three different sky phenomena: clouds, a rainbow, and an aurora. You can cycle between the different phenomena by pressing the spacebar. For the clouds, the light source follows the direction of the mouse, and the asymmetry factor g in the Henyey-Greenstein phase function can be adjusted by pressing + (to increment) or - (to decrement). For the aurora, the camera could be tilted or panned around the scene by pressing the arrow keys, and the exposure (brightness) of the aurora can be changed with + (to increment) or - (to decrement).

The program takes in a single command line argument, which is the path to a text file containing the textures that should be loaded in for the clouds (this defaults to `./textures/cloud_textures.txt`). Each line in the texture file contains the path to the cloud texture, followed by the width, height, and depth of the texture. Cloud textures are generated using `generate_cloud.cpp` and stored in the `textures` folder as raw bytes from 0 to 255 (corresponding to a density of 0 to 1). 

Most of the rendering code is found in the fragment shaders in the `shaders` folder (`auroraFragmentShader.glsl`, `cloudFragmentShader.glsl`, and `rainbowFragmentShader.glsl`).

This assumes a similar setup to the previous OpenGL homework assignments, where external libraries (e.g. GLUT) and convenience classes for working with OpenGL are found outside the repository in `../external` and `../openGlHelper`.