import time
from PIL import Image, ImageDraw, ImageFont
import Adafruit_SSD1306


class OLED:
    WIDTH = 128
    HEIGHT = 64

    def __init__(self):
        # Initialise display
        self.disp = Adafruit_SSD1306.SSD1306_128_64(rst=None)
        self.disp.begin()
        self.disp.clear()
        self.disp.display()

        # Create drawing surface
        self.image = Image.new('1', (self.WIDTH, self.HEIGHT))
        self.draw = ImageDraw.Draw(self.image)

        # Load font
        self.font = ImageFont.load_default()

    def clear(self):
        self.draw.rectangle((0, 0, self.WIDTH, self.HEIGHT), outline=0, fill=0)
        self.disp.image(self.image)
        self.disp.display()

    def show_text(self, text, x=0, y=0):
        self.clear()
        self.draw.text((x, y), text, font=self.font, fill=255)
        self.disp.image(self.image)
        self.disp.display()
    
    def draw_lines(self, lines, x=0, y=0, line_height=10):
        self.clear()
        for i, line in enumerate(lines):
            self.draw.text(
                (x, y + i * line_height),
                line,
                font=self.font,
                fill=255
            )
        self.disp.image(self.image)
        self.disp.display()


def main():
    oled = OLED()
    oled.show_text("Hello, World!")
    time.sleep(2)
    oled.draw_lines([
        f"Temp: {5 / 5:.2f} C",
        f"Time Left: {10} s"
    ])
    time.sleep(2)


    for i in range(10, -1, -1):
        oled.show_text(f"Countdown: {i}")
        time.sleep(1)

if __name__ == "__main__":
    main()