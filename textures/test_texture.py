import argparse

def gen_pixel(x, y, z):
    if (x - 0.5) ** 2 + (y - 0.5) ** 2 + (z - 0.5) ** 2 < 0.22:
        return 255
    return 0

def gen_data(width, height, depth):
  data = []
  for z in range(depth):
    for y in range(height):
      for x in range(width):
        data.append(gen_pixel(
          x/width, 
          y/height, 
          z/depth
        ))
  return data

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument("-o", "--output")
  parser.add_argument("-W", "--width", default="128")
  parser.add_argument("-H", "--height", default="128")
  parser.add_argument("-D", "--depth", default="128")
  args = parser.parse_args()

  data = gen_data(int(args.width), int(args.height), int(args.depth))
  with open(args.output, "wb") as f:
    f.write(bytearray(data))

if __name__ == "__main__":
  main()