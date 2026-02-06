import time
from smbus2 import SMBus

class VL53L0X:
    # Register addresses
    SYSRANGE_START = 0x00
    RESULT_RANGE_STATUS = 0x14

    def __init__(self, bus=1, address=0x29):
        self.bus_num = bus
        self.address = address
        self.bus = SMBus(bus)

    def write_byte(self, reg, value):
        self.bus.write_byte_data(self.address, reg, value)

    def read_byte(self, reg):
        return self.bus.read_byte_data(self.address, reg)

    def read_word(self, reg):
        high = self.read_byte(reg)
        low = self.read_byte(reg + 1)
        return (high << 8) | low

    def start_single_ranging(self):
        self.write_byte(self.SYSRANGE_START, 0x01)

    # add mutex
    def read_distance(self):
        self.start_single_ranging()
        
        # Wait for measurement to complete
        while True:
            status = self.read_byte(self.RESULT_RANGE_STATUS)
            if status & 0x01:
                break
            time.sleep(0.01)

        # Distance is stored at RESULT_RANGE_STATUS + 10
        distance = self.read_word(self.RESULT_RANGE_STATUS + 10)

        # Clear interrupt
        self.write_byte(0x0B, 0x01)

        return distance

    def close(self):
        self.bus.close()


def main():
    sensor = VL53L0X()

    try:
        while True:
            distance = sensor.read_distance()
            print(f"Distance: {distance} mm")
            time.sleep(0.5)

    except KeyboardInterrupt:
        pass
    finally:
        sensor.close()


if __name__ == "__main__":
    main()