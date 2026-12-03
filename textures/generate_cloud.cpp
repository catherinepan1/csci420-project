// Generate a grayscale 3D density volume for the cloud renderer.
//
// one unsigned byte for each voxel (0 = empty, 255 = max density)

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <limits>
#include <string>
#include <vector>
#include <cerrno>

struct Dimensions
{
  int width;
  int height;
  int depth;
};

// command line to int
bool parsePositiveInt(const char* text, int& value)
{
  errno = 0;
  char* end = nullptr;
  const long parsed = std::strtol(text, &end, 10);

  if (errno == ERANGE || end == text || *end != '\0' || parsed <= 0 || parsed > std::numeric_limits<int>::max())
  {
    return false;
  }

  value = static_cast<int>(parsed);
  return true;
}

std::uint32_t hashGrid(int x, int y, int z, std::uint32_t salt = 0)
{
  std::uint32_t hash = static_cast<std::uint32_t>(x) * 0x8da6b343u;
  hash ^= static_cast<std::uint32_t>(y) * 0xd8163841u;
  hash ^= static_cast<std::uint32_t>(z) * 0xcb1ab31fu;
  hash ^= salt;
  hash ^= hash >> 13;
  hash *= 0x85ebca6bu;
  hash ^= hash >> 16;
  return hash;
}

float fade(float value)
{
  return value * value * value *
         (value * (value * 6.0f - 15.0f) + 10.0f);
}

float interpolate(float a, float b, float amount)
{
  return a + amount * (b - a);
}

float gradientDot(std::uint32_t hash, float x, float y, float z)
{
  const int direction = static_cast<int>(hash & 15u);
  const float first = direction < 8 ? x : y;
  const float second = direction < 4 ? y : (direction == 12 || direction == 14 ? x : z);
  const float signedFirst = (direction & 1) == 0 ? first : -first;
  const float signedSecond = (direction & 2) == 0 ? second : -second;
  return signedFirst + signedSecond;
}

// Smooth 3D gradient noise, returning values roughly in [-1, 1].
float perlinNoise(float x, float y, float z)
{
  const int x0 = static_cast<int>(std::floor(x));
  const int y0 = static_cast<int>(std::floor(y));
  const int z0 = static_cast<int>(std::floor(z));
  const int x1 = x0 + 1;
  const int y1 = y0 + 1;
  const int z1 = z0 + 1;

  const float localX = x - static_cast<float>(x0);
  const float localY = y - static_cast<float>(y0);
  const float localZ = z - static_cast<float>(z0);
  const float blendX = fade(localX);
  const float blendY = fade(localY);
  const float blendZ = fade(localZ);

  const float n000 = gradientDot(hashGrid(x0, y0, z0), localX, localY, localZ);
  const float n100 = gradientDot(hashGrid(x1, y0, z0), localX - 1.0f, localY, localZ);
  const float n010 = gradientDot(hashGrid(x0, y1, z0), localX, localY - 1.0f, localZ);
  const float n110 = gradientDot(hashGrid(x1, y1, z0), localX - 1.0f, localY - 1.0f, localZ);
  const float n001 = gradientDot(hashGrid(x0, y0, z1), localX, localY, localZ - 1.0f);
  const float n101 = gradientDot(hashGrid(x1, y0, z1), localX - 1.0f, localY, localZ - 1.0f);
  const float n011 = gradientDot(hashGrid(x0, y1, z1), localX, localY - 1.0f, localZ - 1.0f);
  const float n111 = gradientDot(hashGrid(x1, y1, z1), localX - 1.0f, localY - 1.0f, localZ - 1.0f);

  const float x00 = interpolate(n000, n100, blendX);
  const float x10 = interpolate(n010, n110, blendX);
  const float x01 = interpolate(n001, n101, blendX);
  const float x11 = interpolate(n011, n111, blendX);
  const float y0Value = interpolate(x00, x10, blendY);
  const float y1Value = interpolate(x01, x11, blendY);
  return 0.5f * interpolate(y0Value, y1Value, blendZ);
}

// Add several Perlin scales: broad variation first, finer variation later.
float fractalNoise(float x, float y, float z)
{
  float total = 0.0f;
  float amplitude = 0.5f;
  float frequency = 1.0f;
  float amplitudeSum = 0.0f;

  for (int octave = 0; octave < 4; ++octave)
  {
    total += perlinNoise(x * frequency, y * frequency, z * frequency) * amplitude;
    amplitudeSum += amplitude;
    frequency *= 2.0f;
    amplitude *= 0.5f;
  }

  return total / amplitudeSum;
}

float randomCellValue(int x, int y, int z, std::uint32_t salt)
{
  const std::uint32_t hash = hashGrid(x, y, z, salt);
  return static_cast<float>(hash & 0x00ffffffu) / 16777216.0f;
}

// Worley F1 noise: distance to the nearest deterministic feature point.
float worleyNoise(float x, float y, float z)
{
  const int cellX = static_cast<int>(std::floor(x));
  const int cellY = static_cast<int>(std::floor(y));
  const int cellZ = static_cast<int>(std::floor(z));
  float closestDistanceSquared = std::numeric_limits<float>::max();

  for (int zOffset = -1; zOffset <= 1; ++zOffset)
  {
    for (int yOffset = -1; yOffset <= 1; ++yOffset)
    {
      for (int xOffset = -1; xOffset <= 1; ++xOffset)
      {
        const int featureCellX = cellX + xOffset;
        const int featureCellY = cellY + yOffset;
        const int featureCellZ = cellZ + zOffset;
        const float featureX = featureCellX + randomCellValue(featureCellX, featureCellY, featureCellZ, 0x68bc21ebu);
        const float featureY = featureCellY + randomCellValue(featureCellX, featureCellY, featureCellZ, 0x02e5be93u);
        const float featureZ = featureCellZ + randomCellValue(featureCellX, featureCellY, featureCellZ, 0x967a889bu);

        const float dx = x - featureX;
        const float dy = y - featureY;
        const float dz = z - featureZ;
        const float distanceSquared = dx * dx + dy * dy + dz * dz;
        closestDistanceSquared = std::min(closestDistanceSquared, distanceSquared);
      }
    }
  }

  const float normalizedDistance = std::sqrt(closestDistanceSquared) / 1.7320508f;
  return std::max(0.0f, std::min(1.0f, normalizedDistance));
}

float smoothStep(float edge0, float edge1, float value)
{
  const float amount = std::max(0.0f, std::min(1.0f, (value - edge0) / (edge1 - edge0)));
  return amount * amount * (3.0f - 2.0f * amount);
}

float ellipsoidField(float x, float y, float z, float centerX, float centerY, float centerZ,
                     float radiusX, float radiusY, float radiusZ)
{
  const float dx = (x - centerX) / radiusX;
  const float dy = (y - centerY) / radiusY;
  const float dz = (z - centerZ) / radiusZ;
  return 1.0f - std::sqrt(dx * dx + dy * dy + dz * dz);
}

// Union of a flatter base and several overlapping puffs.
float cloudEnvelope(float x, float y, float z)
{
  const float base = ellipsoidField(x, y, z, 0.0f, -0.43f, 0.0f, 0.82f, 0.30f, 0.72f);
  const float leftPuff = ellipsoidField(x, y, z, -0.38f, -0.03f, 0.0f, 0.52f, 0.59f, 0.55f);
  const float centerPuff = ellipsoidField(x, y, z, 0.02f, 0.12f, 0.0f, 0.56f, 0.72f, 0.61f);
  const float rightPuff = ellipsoidField(x, y, z, 0.42f, -0.08f, 0.0f, 0.48f, 0.58f, 0.53f);

  return std::max(std::max(base, leftPuff), std::max(centerPuff, rightPuff));
}

// Return placeholder density at centered volume coordinates in [-1, 1]^3.
float densityAt(float x, float y, float z)
{
  const float envelope = cloudEnvelope(x, y, z);
  const float broadNoise = fractalNoise(x * 2.4f, y * 2.4f, z * 2.4f);
  const float shapeField = envelope + broadNoise * 1.6f;

  // Inverted Worley noise erodes small pockets out of the cloud body.
  const float worley = worleyNoise(x * 6.0f, y * 6.0f, z * 6.0f);
  const float erosion = (1.0f - worley) * 0.12f;
  const float edgeDensity = smoothStep(-0.08f, 0.12f, shapeField - erosion);

  const float interiorNoise = fractalNoise(x * 4.0f, y * 4.0f, z * 4.0f);
  const float interiorDensity = 0.75f + 0.25f * (0.5f + 0.5f * interiorNoise);
  return edgeDensity * interiorDensity;
}

// Adapted from centered grid mapping in HW1
float gridCoordinate(int index, int dimension)
{
  if (dimension > 1)
  {
    return 2.0f * static_cast<float>(index) / static_cast<float>(dimension - 1) - 1.0f;
  }

  return 0.0f;

}

// Create 3D Array
bool generateVolume(const Dimensions& dims, std::vector<std::uint8_t>& data)
{
  const std::size_t width = static_cast<std::size_t>(dims.width);
  const std::size_t height = static_cast<std::size_t>(dims.height);
  const std::size_t depth = static_cast<std::size_t>(dims.depth);
  const std::size_t maxSize = std::numeric_limits<std::size_t>::max();
  if (width > maxSize / height)
  {
    return false;
  }

  const std::size_t planeSize = width * height;
  if (planeSize > maxSize / depth)
  {
    return false;
  }
  const std::size_t voxelCount = planeSize * depth;
  const std::size_t maxWriteSize = static_cast<std::size_t>(std::numeric_limits<std::streamsize>::max());
  if (voxelCount > maxWriteSize)
  {
    return false;
  }

  data.resize(voxelCount);

  std::size_t offset = 0;
  for (int zIndex = 0; zIndex < dims.depth; ++zIndex)
  {
    const float z = gridCoordinate(zIndex, dims.depth);
    for (int yIndex = 0; yIndex < dims.height; ++yIndex)
    {
      const float y = gridCoordinate(yIndex, dims.height);
      for (int xIndex = 0; xIndex < dims.width; ++xIndex)
      {
        const float x = gridCoordinate(xIndex, dims.width);
        const float density = std::max(0.0f, std::min(1.0f, densityAt(x, y, z)));
        data[offset++] = static_cast<std::uint8_t>(std::lround(density * 255.0f));
      }
    }
  }
  return true;
}

int main(int argc, char* argv[])
{
  Dimensions dims{128, 128, 128};
  std::string output_path;

  for (int i = 1; i < argc; ++i)
  {
    const std::string option = argv[i];
    if (i + 1 >= argc)
    {
      std::cerr << "Missing value for option: " << option << '\n';
      return 1;
    }
    const char* value = argv[++i];
    if (option == "--output")
    {
      output_path = value;
    }
    else if (option == "--width")
    {
      if (!parsePositiveInt(value, dims.width))
      {
        std::cerr << "Width must be a positive integer.\n";
        return 1;
      }
    }
    else if (option == "--height")
    {
      if (!parsePositiveInt(value, dims.height))
      {
        std::cerr << "Height must be a positive integer.\n";
        return 1;
      }
    }
    else if (option == "--depth")
    {
      if (!parsePositiveInt(value, dims.depth))
      {
        std::cerr << "Depth must be a positive integer.\n";
        return 1;
      }
    }
    else
    {
      std::cerr << "Unknown option: " << option << '\n';
      return 1;
    }

  }
  if (output_path.empty())
  {
    std::cerr << "Usage: " << argv[0] << " --output <file.raw> [--width N] [--height N] [--depth N]\n";
    return 1;
  }

  std::vector<std::uint8_t> data;
  if (!generateVolume(dims, data))
  {
    std::cerr << "Requested volume dimensions are too large.\n";
    return 1;
  }

  std::ofstream output(output_path.c_str(), std::ios::binary);
  if (!output)
  {
    std::cerr << "Could not open output file: " << output_path << '\n';
    return 1;
  }
  output.write(reinterpret_cast<const char*>(data.data()), static_cast<std::streamsize>(data.size()));
  if (!output)
  {
    std::cerr << "Failed while writing output file: " << output_path << '\n';
    return 1;
  }

  std::cout << "Wrote " << dims.width << " x " << dims.height << " x "
            << dims.depth << " density volume (" << data.size()
            << " bytes) to " << output_path << '\n';
  return 0;
}