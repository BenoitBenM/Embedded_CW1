# Website and Video

- Visit the live website: [Mug'sHot Website](https://benoitbenm.github.io/Embedded_CW_Website/) 
- Watch the video on YouTube (HD + subtitles available): [Alternative ytb link](https://www.youtube.com/watch?v=a-8a_gUIr0M&feature=youtu.be)

-- lower resolution version on website due to music copyrights --

# Mug'sHot - System Overview

<img width="300" height="300" alt="image" src="https://github.com/user-attachments/assets/9b80de97-279c-444c-8818-20b8e205dde3" />

<img width="300" height="300" alt="image" src="https://github.com/user-attachments/assets/133b0bab-3aa2-48d3-8c45-c8674b31ed77" />

## 🎯 Project Description
**Mug'sHot** is a smart beverage temperature monitoring system that notifies users when their drink reaches the perfect temperature. The device uses advanced sensors and predictive algorithms to ensure you never burn your tongue or let your coffee go cold again.


### Hardware Components (Raspberry Pi + Sensors)
- **Adafruit TMP006** - IR thermopile sensor for non-contact temperature measurement
- **Load Cell** - Weight sensor for cup detection and mass measurement
- **VL53L0X** - Time-of-Flight (ToF) distance sensor for backup cup detection
- **Raspberry Pi** - Runs firmware, processes sensor data, communicates via MQTT

### Backend Infrastructure
- **MQTT Broker** - Message queue for reliable Pi-to-cloud communication
- **MySQL Database** - Stores user preferences, coffee sessions, and temperature history
- **Python Backend** - Handles data processing, user management, and prediction algorithms

### Mobile Application
- **Flutter App** - Cross-platform mobile interface
- Real-time temperature graphs and countdown timers
- Push notifications when the target temperature is reached
- User settings (target temperature, mug weight)

## How It Works

1. **Cup Detection**: Load cell and ToF sensor detect when a cup is placed on the device and whether it is full or empty for calibration
2. **Temperature Monitoring**: TMP006 measures drink temperature every 5 seconds via infrared
3. **Data Transmission**: Raspberry Pi sends sensor data to the cloud via MQTT broker
4. **Temperature Prediction**: Backend uses **Newton's Law of Cooling** to predict when the drink will reach target temperature:
   ```
   T(t) = T_ambient + (T_initial - T_ambient) × e^(-kt)
   where k = hA/mc (heat transfer coefficient)
   ```
5. **Mobile Updates**: App polls database every ~5 seconds for live temperature graphs
6. **Notification**: User receives push notification when the drink reaches their perfect temperature

## Key Features

- ✅ **Smart Cup Detection** - Automatic start when cup is placed
- ✅ **Non-Contact Temperature Sensing** - Accurate IR thermopile measurement
- ✅ **Predictive Algorithm** - Learns user's mug characteristics over time
- ✅ **Real-Time Visualization** - Live temperature graphs with countdown
- ✅ **Custom Target Temps** - User-configurable for hot and cold drinks
- ✅ **Push Notifications** - Never miss the perfect sip
- ✅ **Offline usage** - Even offline, the device will display temperature and an estimated wait time
- ✅ **Scaling** - Fully functional accounts system. Ability to add numerous separate devices and scale. 




## Physical design notes:

- Fully custom-designed and printed in PLA
- Designed to accommodate different cup sizes while naturally letting them fit in the center of the plate
- Thermopile mounted to avoid steam (not directly above the cup) and to only pick up the mug's temperature (high enough/low enough)
- Discrete holes and plates to hide cables and screws
- Easy to disassemble. 



