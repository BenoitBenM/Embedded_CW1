from smbus2 import SMBus
import time

# Constants for the OLED
OLED_I2C_ADDRESS = 0x3C
OLED_WIDTH = 128
OLED_HEIGHT = 64

# SSD1306 Commands
SET_CONTRAST = 0x81
DISPLAY_ON = 0xAF
DISPLAY_OFF = 0xAE
NORMAL_DISPLAY = 0xA6
INVERT_DISPLAY = 0xA7
DISPLAY_CLOCK_DIV = 0xD5
MULTIPLEX = 0xA8
DISPLAY_OFFSET = 0xD3
START_LINE = 0x40
CHARGE_PUMP = 0x8D
MEMORY_MODE = 0x20
SEG_REMAP = 0xA1
COM_SCAN_DEC = 0xC8
COM_PINS = 0xDA
PRECHARGE = 0xD9
VCOM_DETECT = 0xDB
ENTIRE_DISPLAY_ON = 0xA4
COLUMN_ADDR = 0x21
PAGE_ADDR = 0x22

SEGMENTS = {
    '0': ('a','b','c','d','e','f'),
    '1': ('b','c'),
    '2': ('a','b','g','e','d'),
    '3': ('a','b','c','d','g'),
    '4': ('f','g','b','c'),
    '5': ('a','f','g','c','d'),
    '6': ('a','f','e','d','c','g'),
    '7': ('a','b','c'),
    '8': ('a','b','c','d','e','f','g'),
    '9': ('a','b','c','d','f','g'),
}

SEGMENT_RECTS = {
    'a': (2, 0, 12, 3),
    'b': (13, 2, 3, 8),
    'c': (13, 13, 3, 8),
    'd': (2, 21, 12, 3),
    'e': (0, 13, 3, 8),
    'f': (0, 2, 3, 8),
    'g': (2, 10, 12, 3),
}


class OLED:
    def __init__(self, bus_number=1, address=OLED_I2C_ADDRESS):
        self.bus = SMBus(bus_number)
        self.address = address
        self.width = OLED_WIDTH
        self.height = OLED_HEIGHT
        self.pages = self.height // 8
        self.buffer = [0x00] * (self.width * self.pages)
        self.init_display()

    def write_cmd(self, cmd):
        self.bus.write_byte_data(self.address, 0x00, cmd)

    def write_data(self, data):
        if isinstance(data, list):
            for b in data:
                self.bus.write_byte_data(self.address, 0x40, b)
        else:
            self.bus.write_byte_data(self.address, 0x40, data)

    def init_display(self):
        for cmd in (
            DISPLAY_OFF,
            DISPLAY_CLOCK_DIV, 0x80,
            MULTIPLEX, 0x3F,
            DISPLAY_OFFSET, 0x00,
            START_LINE | 0x00,
            CHARGE_PUMP, 0x14,
            MEMORY_MODE, 0x00,
            SEG_REMAP,
            COM_SCAN_DEC,
            COM_PINS, 0x12,
            SET_CONTRAST, 0xCF,
            PRECHARGE, 0xF1,
            VCOM_DETECT, 0x40,
            ENTIRE_DISPLAY_ON,
            NORMAL_DISPLAY,
            DISPLAY_ON
        ):
            self.write_cmd(cmd)
        self.clear()
        self.show()

    def clear(self):
        self.buffer = [0x00] * (self.width * self.pages)

    def show(self):
        self.write_cmd(COLUMN_ADDR)
        self.write_cmd(0)
        self.write_cmd(self.width - 1)
        self.write_cmd(PAGE_ADDR)
        self.write_cmd(0)
        self.write_cmd(self.pages - 1)
        self.write_data(self.buffer)

    def draw_cup_detected():
        pass

    def draw_countdown(self, time_left, x=0, y=0):
        for ch in str(time_left):
            self.draw_digit_7seg(ch, x, y)
            x += 18

    def draw_digit_7seg(self, digit, x0, y0):
        if digit not in SEGMENTS:
            return

        # clear 16x24 pixel area first
        for dx in range(16):
            for dy in range(24):
                px = x0 + dx
                py = y0 + dy
                if 0 <= px < self.width and 0 <= py < self.height:
                    page = py // 8
                    bit = py % 8
                    idx = page * self.width + px
                    self.buffer[idx] &= ~(1 << bit)  # clear bit

        # draw new digit
        for seg in SEGMENTS[digit]:
            x, y, w, h = SEGMENT_RECTS[seg]
            for dx in range(w):
                for dy in range(h):
                    px = x0 + x + dx
                    py = y0 + y + dy
                    if 0 <= px < self.width and 0 <= py < self.height:
                        page = py // 8
                        bit = py % 8
                        idx = page * self.width + px
                        self.buffer[idx] |= (1 << bit)
    
    def draw(ready):
        pass

if __name__ == "__main__":
    oled = OLED()
    oled.clear()

    oled.draw_countdown(1)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(2)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(3)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(4)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(5)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(6)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(7)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(8)
    oled.show()
    time.sleep(1)
    oled.draw_countdown(9,10)
    oled.show()
    time.sleep(1)

    oled.clear()
    oled.show()
