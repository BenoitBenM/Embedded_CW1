# Firmware

This folder contains the firmware for the Mug's Hot device. It reads sensors, communicates with the backend over MQTT, updates the OLED display, and handles any on-device logic used by the system.

## How To Run

On the Raspberry Pi run

```bash
git clone https://github.com/BenoitBenM/Embedded_CW1.git
python3 Firmware/main.py
```

### Run on boot (as daemon)

```bash
sudo vim /etc/systemd/system/mugshot.service
```

Enter:

```bash
[Unit]
Description=Mugshot Python Service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=<user>
WorkingDirectory=/home/pi/Firmware
ExecStart=/usr/bin/python3 -u /home/<user>/Firmware/main.py
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

#### Enable and Run Daemon:

```bash
sudo systemctl daemon-reload
sudo systemctl enable mugshot.service
sudo systemctl start mugshot.service
```

#### Check status:

```bash
systemctl status mugshot.service
```

## Key files

- main.py: entry point for the firmware application.
- LoadCell.py: custom I2C library to interface with the load cell through an ADS1115.
- TMP006.py: custom I2C library for reading the temperature data
- VL53L0X.py: custom I2C library for detecting the presence of the cup and its radius
- oled.py: wrapper script to allow for text to be sent to the screen.
- oled-custom.py: attempt at writing a custom oled I2C library but can only output numbers as 7 segment displays.
