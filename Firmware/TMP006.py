import math
from smbus2 import SMBus
import time

# I2C defaults
TMP006_I2C_ADDR = 0x40
TMP006_BUS = 1

# Registers
REG_VOBJ   = 0x00
REG_TAMB   = 0x01
REG_CONFIG = 0x02
REG_MANID  = 0xFE
REG_DEVID  = 0xFF

# Config values
CFG_MODEON = 0x7000
CFG_DRDYEN = 0x0100
CFG_16SAMP = 0x0800

# Calibration constants (TI SBOU107)
B0   = -0.0000294
B1   = -0.00000057
B2   = 0.00000000463
C2   = 13.4
TREF = 298.15
A1   = 0.00175
A2   = -0.00001678
S0   = 6.4e-14


class TMP006:
    def __init__(self, bus=TMP006_BUS, address=TMP006_I2C_ADDR):
        self.bus = SMBus(bus)
        self.address = address
        self._init_sensor()

    def _init_sensor(self):
        config = CFG_MODEON | CFG_DRDYEN | CFG_16SAMP
        config = ((config & 0xFF) << 8) | (config >> 8)
        self.bus.write_word_data(self.address, REG_CONFIG, config)

        man_id = self._read_u16(REG_MANID)
        dev_id = self._read_u16(REG_DEVID)

        if man_id != 0x5449 or dev_id != 0x0067:
            raise RuntimeError("TMP006 not detected")

    def close(self):
        self.bus.close()

    def _read_u16(self, reg):
        value = self.bus.read_word_data(self.address, reg)
        return ((value & 0xFF) << 8) | (value >> 8)

    def _read_s16(self, reg):
        val = self._read_u16(reg)
        if val & 0x8000:
            val -= 65536
        return val

    def _read_raw_die(self):
        raw = self._read_s16(REG_TAMB)
        return raw >> 2

    def _read_raw_voltage(self):
        return self._read_s16(REG_VOBJ)

    def read_die_temperature(self):
        t_die = self._read_raw_die()
        return t_die * 0.03125

    def read_object_temperature(self):
        t_die = self._read_raw_die() * 0.03125 + 273.15
        v_obj = self._read_raw_voltage() * 156.25e-9

        t_die_ref = t_die - TREF

        S = S0 * (1 + A1 * t_die_ref + A2 * t_die_ref ** 2)
        Vos = B0 + B1 * t_die_ref + B2 * t_die_ref ** 2
        f_vobj = (v_obj - Vos) + C2 * (v_obj - Vos) ** 2

        term = t_die ** 4 + f_vobj / S
        if term < 0:
            return float('nan')
        t_obj = term ** 0.25

        return t_obj - 273.15
    
    def read_liquid_temp(self):
        obj_temp = self.read_object_temperature()
        die_temp = self.read_die_temperature()
        if obj_temp <= die_temp:
            return obj_temp
        else:
            return (obj_temp - die_temp)*2.947 + die_temp

def main():
    sensor = TMP006()

    try:
        while True:
            die = sensor.read_die_temperature()
            obj = sensor.read_object_temperature()
            liquid = sensor.read_liquid_temp()
            print(f"Die: {die:.2f} °C | Object: {obj:.2f} °C | Liquid: {liquid:.2f} °C")
            time.sleep(0.1)

    except KeyboardInterrupt:
        pass
    finally:
        sensor.close()

if __name__ == "__main__":
    main()