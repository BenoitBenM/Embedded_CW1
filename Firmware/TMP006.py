from Firmware.tof import VL53L0X
from smbus2 import SMBus
import time
import math


# Registers
REG_VOBJ = 0x00
REG_TDIE = 0x01
REG_CONFIG = 0x02
REG_MANUFACTURER_ID = 0xFE
REG_DEVICE_ID = 0xFF

# Config bits
CONFIG_RESET = 0x8000
CONFIG_MODE_ON = 0x7400  # Continuous conversion
CONFIG_DRDY_EN = 0x0100

class TMP006:
    def __init__(self, bus=1, address=0x40):
        self.bus = SMBus(bus)
        self.address = address
        self._configure()

    def _write16(self, reg, value):
        msb = (value >> 8) & 0xFF
        lsb = value & 0xFF
        self.bus.write_i2c_block_data(self.address, reg, [msb, lsb])

    def _read16(self, reg):
        data = self.bus.read_i2c_block_data(self.address, reg, 2)
        value = (data[0] << 8) | data[1]
        if value & 0x8000:
            value -= 1 << 16
        return value

    def _configure(self):
        self._write16(REG_CONFIG, CONFIG_RESET)
        time.sleep(0.1)
        self._write16(REG_CONFIG, CONFIG_MODE_ON | CONFIG_DRDY_EN)
        time.sleep(0.1)

    def read_die_temperature(self):
        raw = self._read16(REG_TDIE)
        return raw * 0.03125  # °C per LSB

    def read_object_temperature(self):
        # Read raw values
        vobj = self._read16(REG_VOBJ) * 156.25e-9
        tdie_c = self.read_die_temperature()
        tdie_k = tdie_c + 273.15

        # TMP006 calibration constants (from datasheet)
        S0 = 6.4e-14
        A1 = 1.75e-3
        A2 = -1.678e-5
        B0 = -2.94e-5
        B1 = -5.7e-7
        B2 = 4.63e-9
        C2 = 13.4
        TREF = 298.15

        S = S0 * (1 + A1 * (tdie_k - TREF) + A2 * (tdie_k - TREF)**2)
        Vos = B0 + B1 * (tdie_k - TREF) + B2 * (tdie_k - TREF)**2
        fObj = (vobj - Vos) + C2 * (vobj - Vos)**2

        tobj_k = (tdie_k**4 + (fObj / S))**0.25
        return tobj_k - 273.15

    def read_ids(self):
        man = self._read16(REG_MANUFACTURER_ID)
        dev = self._read16(REG_DEVICE_ID)
        return man, dev
    
    def close(self):
        self.bus.close()

def main():
    sensor = TMP006()

    try:
        while True:
            die = sensor.read_die_temperature()
            obj = sensor.read_object_temperature()
            print(f"Die: {die:.2f} °C | Object: {obj:.2f} °C")
            time.sleep(1)

    except KeyboardInterrupt:
        pass
    finally:
        sensor.close()

if __name__ == "__main__":
    main()