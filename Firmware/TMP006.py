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
CONFIG_MODE_ON = 0x7000  # Continuous conversion
CONFIG_CR_4 = 0x0400     # 4 samples per conversion (more stable)
CONFIG_DRDY_EN = 0x0100  # Data ready enable

class TMP006:
    def __init__(self, bus=1, address=0x40):
        self.bus = SMBus(bus)
        self.address = address
        self.temp_history = []  # For moving average
        self.max_history = 10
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
    
    def _wait_for_data_ready(self, timeout=2.0):
        """Wait for sensor to have new data ready"""
        start_time = time.time()
        while (time.time() - start_time) < timeout:
            config = self.bus.read_i2c_block_data(self.address, REG_CONFIG, 2)
            config_val = (config[0] << 8) | config[1]
            if config_val & 0x0080:  # DRDY bit
                return True
            time.sleep(0.01)
        return False

    def _configure(self):
        self._write16(REG_CONFIG, CONFIG_RESET)
        time.sleep(0.5)
        self._write16(REG_CONFIG, CONFIG_MODE_ON | CONFIG_CR_4 | CONFIG_DRDY_EN)
        time.sleep(1.0)

    def read_die_temperature(self):
        raw = self._read16(REG_TDIE)
        raw >>= 2
        return raw * 0.03125

    def read_object_temperature(self):
        # Wait for new data to be ready
        if not self._wait_for_data_ready():
            # If timeout, return die temp as fallback
            return self.read_die_temperature()
        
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

        # Calculate object temperature with validation
        temp_sum = tdie_k**4 + (fObj / S)
        
        # If negative, use die temperature
        if temp_sum < 0:
            tobj_c = tdie_c
        else:
            tobj_k = temp_sum**0.25
            tobj_c = tobj_k - 273.15
        
        # Sanity check: object temp should be within reasonable range
        if tobj_c < -40 or tobj_c > 125:
            tobj_c = tdie_c
        
        # Add to history for moving average
        self.temp_history.append(tobj_c)
        if len(self.temp_history) > self.max_history:
            self.temp_history.pop(0)
        
        # If we don't have enough history, return current reading
        if len(self.temp_history) < 3:
            return tobj_c
        
        # Use median filter to reject outliers
        sorted_temps = sorted(self.temp_history)
        median_temp = sorted_temps[len(sorted_temps) // 2]
        
        # Filter out values too far from median (outlier rejection)
        filtered = [t for t in self.temp_history if abs(t - median_temp) < 20]
        
        # Return average of filtered values
        if filtered:
            return (sum(filtered) / len(filtered)-20) * 1.5 + 20
        else:
            return (median_temp -20) * 1.5 + 20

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
            time.sleep(0.1)

    except KeyboardInterrupt:
        pass
    finally:
        sensor.close()

if __name__ == "__main__":
    main()