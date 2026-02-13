import LoadCell
import TMP006
import VL53L0X
import oled
import paho.mqtt.client as mqtt
import json
import time
from threading import Lock
from datetime import datetime, timedelta

# MQTT Configuration
MQTT_BROKER = "45.55.48.229"
MQTT_PORT = 1883
# USER = "1"  # Change this to your user ID
DEVICE = "000001"  # Change this to your device ID

# Thread-safe locks for sensor access
load_cell_lock = Lock()
tmp006_lock = Lock()
vl53l0x_lock = Lock()
prediction_lock = Lock()

time_remaining = -1
mqtt_connected = False
PERFECT_TEMP = 50.0  # target temp reference
COOLING_FACTOR = 60  # seconds per degree difference


# Initialize sensors
load_cell = LoadCell.LoadCell(bus_id=1, address=0x48, gain_index=5)
temp_sensor = TMP006.TMP006(bus=1, address=0x40)
distance_sensor = VL53L0X.VL53L0X(bus=1, address=0x29)
oled_display = oled.OLED()

# MQTT callbacks
def on_connect(client, userdata, flags, rc):
    global mqtt_connected
    if rc == 0:
        mqtt_connected = True
        print(f"Connected to MQTT broker at {MQTT_BROKER}")
        topic = f"mugshot/{DEVICE}/predictions"
        client.subscribe(topic)
        print(f"Subscribed to {topic}")
    else:
        mqtt_connected = False
        print(f"Failed to connect, return code {rc}")

def on_publish(client, userdata, mid):
    print(f"Message {mid} published")

def on_message(client, userdata, msg):
    """Handle incoming MQTT messages"""
    global time_remaining
    if msg.topic == f"mugshot/{DEVICE}/predictions":
        try:
            data = json.loads(msg.payload.decode())
            time_remaining = data.get("time_remaining")
            print(f"Received time_remaining: {time_remaining} seconds")
        except Exception as e:
            print(f"Error parsing prediction message: {e}")

def on_disconnect(client, userdata, rc):
    global mqtt_connected
    mqtt_connected = False
    print(f"Disconnected from MQTT (rc={rc})")


# Create MQTT client
client = mqtt.Client()
client.on_connect = on_connect
client.on_publish = on_publish
client.on_message = on_message
client.on_disconnect = on_disconnect

def publish_data(weight, obj_temp, radius):
    """Publish combined sensor data to MQTT broker"""
    topic = f"mugshot/{DEVICE}/readings"
    payload = json.dumps({
        "temperature": round(obj_temp, 2),
        "weight": round(weight, 3),
        "cup_radius": round(radius, 2),
        "timestamp": datetime.now().isoformat()
    })
    client.publish(topic, payload)
    print(f"Published to {topic}: {payload}")


def publish_cup(detected):
    """Publish cup detection status to MQTT broker"""
    topic = f"mugshot/{DEVICE}/cup_detection"
    payload = json.dumps({
        "cup_detected": detected,
        "timestamp": datetime.now().isoformat()
    })
    client.publish(topic, payload)
    print(f"Published to {topic}: {payload}")


def cup_detected():
    """Detect if a cup is present based on distance sensor and load cell"""
    distance = None
    weight = None
    
    with vl53l0x_lock:
        try:
            distance = distance_sensor.read_distance()
        except Exception as e:
            print(f"Error reading VL53L0X for cup detection: {e}")
            return False
    
    with load_cell_lock:
        try:
            weight = load_cell.get_weight()
        except Exception as e:
            print(f"Error reading LoadCell for cup detection: {e}")
            return False
    
    return (30 < distance < 150) or (weight > 100)

def read_time_left():
    """Read the latest prediction data from MQTT topic"""
    return time_remaining


def format_ready_time(seconds_left):
    """Return local time string for when the drink will be ready."""
    ready_at = datetime.now() + timedelta(seconds=max(0, seconds_left))
    return ready_at.strftime("%H:%M")
    

def main():
    global mqtt_connected

    print(f"Starting system...")

    client.loop_start()

    last_reconnect_attempt = 0
    reconnect_interval = 5  # seconds

    try:
        while True:

            # Attempt reconnect if not connected
            if not mqtt_connected:
                now = time.time()
                if now - last_reconnect_attempt > reconnect_interval:
                    try:
                        print("Attempting MQTT connection...")
                        client.connect(MQTT_BROKER, MQTT_PORT, 60)
                    except Exception:
                        print("MQTT connection failed. Running offline.")
                    last_reconnect_attempt = now

            if cup_detected():
                print("Cup detected")

                av_weight = 0
                av_temp = 0
                av_radius = 0

                for _ in range(10):
                    with load_cell_lock:
                        try:
                            weight = load_cell.get_weight()
                        except Exception:
                            weight = 0

                    with tmp006_lock:
                        try:
                            obj_temp = temp_sensor.read_liquid_temp()
                        except Exception:
                            obj_temp = 0

                    with vl53l0x_lock:
                        try:
                            cup_radius = 75 - distance_sensor.read_distance()
                        except Exception:
                            cup_radius = 0

                    av_weight += weight
                    av_temp += obj_temp
                    av_radius += cup_radius

                    time.sleep(0.2)

                avg_weight = av_weight / 10
                avg_temp = av_temp / 10
                avg_radius = av_radius / 10

                # ONLINE MODE
                if mqtt_connected:
                    publish_data(avg_weight, avg_temp, avg_radius)
                    time_left = read_time_left()
                    if time_left is None:
                        time_left = 0

                # OFFLINE MODE
                else:
                    # cooling estimate
                    print("Running in offline")
                    temp_diff = max(0, avg_temp - PERFECT_TEMP)
                    time_left = int(temp_diff * COOLING_FACTOR)

                print(f"Time left: {time_left} seconds")

                if time_left <= 0:
                    oled_display.show_text("Ready")
                
                else:
                    ready_at = format_ready_time(time_left)
                    oled_display.draw_lines([
                        f"Temp: {avg_temp:.0f}C",
                        #f"Left: {time_left//60}:{time_left%60:02}",
                        f"Ready at:",
                        f"{ready_at}"
                    ])

            else:
                print("No cup detected")
                oled_display.draw_lines([
                        f"No cup",
                        f"detected"
                    ])


            time.sleep(1)

    except KeyboardInterrupt:
        print("Stopping...")

    finally:
        client.loop_stop()
        client.disconnect()
        temp_sensor.close()
        distance_sensor.close()
        print("Clean shutdown")


if __name__ == "__main__":
    main() 