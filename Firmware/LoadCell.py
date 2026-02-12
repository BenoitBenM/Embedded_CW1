from smbus2 import SMBus
import time

class LoadCell:
    def __init__(self, bus_id=1, address=0x48, gain_index=5, data_rate=0x0080):
        """
        gain_index: 
            0: +/-6.144V, 1: +/-4.096V, 2: +/-2.048V, 
            3: +/-1.024V, 4: +/-0.512V, 5: +/-0.256V (best)
        """
        self.bus = SMBus(bus_id)
        self.address = address
        self.offset = -128
        self.scale_factor = 2720000.000000

        # Gain settings and their corresponding LSB (Volts per bit)
        gains = [0x0000, 0x0200, 0x0400, 0x0600, 0x0800, 0x0A00]
        lsbs  = [6.144,  4.096,  2.048,  1.024,  0.512,  0.256]
        
        self.gain_bits = gains[gain_index]
        self.lsb = lsbs[gain_index] / 32768.0

        # Config bits: Operational Status + Differential AIN0-AIN1 + Gain + Mode + Data Rate + Comp
        self.base_config = 0x8000 | 0x0000 | self.gain_bits | 0x0100 | data_rate | 0x0003

    # add a mutex here
    def _read_adc(self):
        # Trigger conversion
        self.bus.write_i2c_block_data(
            self.address, 0x01, [(self.base_config >> 8) & 0xFF, self.base_config & 0xFF]
        )
        
        time.sleep(0.02)
        
        # Read conversion register
        data = self.bus.read_i2c_block_data(self.address, 0x00, 2)
        value = (data[0] << 8) | data[1]
        
        # Two's complement for negative values
        if value & 0x8000:
            value -= 1 << 16
        return value * self.lsb

    def tare(self):
        print("Taring")
        self.offset = self._read_adc()
        print(f"Offset set to {self.offset:.6f} V")
        return self.offset

    def set_scale(self, known_weight):
        raw_voltage = self._read_adc()
        reading = raw_voltage - self.offset
        if reading == 0:
            raise ValueError("No voltage change detected")
        self.scale_factor = known_weight / reading
        print(f"Scale factor set to {self.scale_factor:.6f} g/V")
        return self.scale_factor

    def get_weight(self):
        return (self._read_adc()  * self.scale_factor) - self.offset


if __name__ == "__main__":
    lc = LoadCell(bus_id=1, address=0x48, gain_index=5)

    input("Clear scale and press Enter to tare")
    lc.tare()

    weight_val = float(input("Enter known weight value: "))
    input(f"Place {weight_val} on scale and press Enter")
    lc.set_scale(weight_val)

    print("Reading weight")
    try:
        while True:
            print(f"Weight: {lc.get_weight():.3f}")
            time.sleep(0.1)
    except KeyboardInterrupt:
        print("\nDone.")