import time
from PIL import Image, ImageDraw, ImageFont
import Adafruit_SSD1306

# SSD1306 OLED display width and height
WIDTH = 128
HEIGHT = 64

# Initialise I2C OLED
disp = Adafruit_SSD1306.SSD1306_128_64(rst=None)
disp.begin()
disp.clear()
disp.display()

# Create blank image for drawing
image = Image.new('1', (WIDTH, HEIGHT))
draw = ImageDraw.Draw(image)

# Load default font
font = ImageFont.load_default()

# Function to display text
def show_text(text):
    draw.rectangle((0, 0, WIDTH, HEIGHT), outline=0, fill=0)  # Clear screen
    draw.text((0, 0), text, font=font, fill=255)
    disp.image(image)
    disp.display()

# Display static text
show_text("Hello, World!")
time.sleep(2)

# Countdown from 10 to 0
for i in range(10, -1, -1):
    draw.rectangle((0, 0, WIDTH, HEIGHT), outline=0, fill=0)  # Clear screen
    draw.text((0, 0), f"Countdown: {i}", font=font, fill=255)
    disp.image(image)
    disp.display()
    time.sleep(1)