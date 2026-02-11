import LoadCell
import TMP006
import VL53L0X
import oled
import paho.mqtt.client as mqtt
import json
import time
from threading import Lock
from datetime import datetime

# MQTT Configuration
MQTT_BROKER = "45.55.48.229"
MQTT_PORT = 1883
USER = "1"  # Change this to your user ID
DEVICE = "000001"  # Change this to your device ID

# Thread-safe locks for sensor access
load_cell_lock = Lock()
tmp006_lock = Lock()
vl53l0x_lock = Lock()
prediction_lock = Lock()

time_remaining = -1


# Initialize sensors
load_cell = LoadCell.LoadCell(bus_id=1, address=0x48, gain_index=5)
temp_sensor = TMP006.TMP006(bus=1, address=0x40)
distance_sensor = VL53L0X.VL53L0X(bus=1, address=0x29)
oled_display = oled.OLED()

# MQTT callbacks
def on_connect(client, userdata, flags, rc):
    if rc == 0:
        print(f"Connected to MQTT broker at {MQTT_BROKER}")
        # Subscribe to predictions topic
        topic = f"mugshot/{DEVICE}/predictions"
        client.subscribe(topic)
        print(f"Subscribed to {topic}")
    else:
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
    if rc != 0:
        print(f"Unexpected disconnection. Return code: {rc}")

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
    
    return (30 < distance < 150) and (weight > 100)

def read_time_left():
    """Read the latest prediction data from MQTT topic"""
    return time_remaining
    

def main():
    print(f"Connecting to MQTT broker at {MQTT_BROKER}:{MQTT_PORT}")
    
    try:
        # Connect to MQTT broker
        client.connect(MQTT_BROKER, MQTT_PORT, 60)
        client.loop_start()
        
        # Wait for connection
        time.sleep(2)
        
        # Main loop - read and publish every 1 second
        while True:
            time_left = -1
            while cup_detected():
                print("Cup detected")
                av_weight = 0
                prev_weight = 0
                av_temp = 0
                prev_temp = 0
                av_radius = 0
                prev_radius = 0

                for _ in range(10):  # Publish 5 times at 1-second intervals
                    with load_cell_lock:
                        try:
                            weight = load_cell.get_weight()
                            print(f"Weight: {weight:.3f} g")
                        except Exception as e:
                            print(f"Error reading LoadCell: {e}")
                            weight = prev_weight
                    with tmp006_lock:
                        try:
                            obj_temp = temp_sensor.read_object_temperature()
                            print(f"Object Temperature: {obj_temp:.2f} °C")
                        except Exception as e:
                            print(f"Error reading TMP006: {e}")
                            obj_temp = prev_temp
                    with vl53l0x_lock:
                        try:
                            cup_radius = 75 - distance_sensor.read_distance()
                            print(f"Distance: {cup_radius} mm")
                        except Exception as e:
                            print(f"Error reading VL53L0X: {e}")
                            cup_radius = prev_radius
                    av_weight += weight
                    av_temp += obj_temp
                    av_radius += cup_radius
                    time.sleep(0.2)
                
                prev_temp = av_temp / 10
                prev_weight = av_weight / 10
                prev_radius = av_radius / 10
                publish_data(prev_weight, prev_temp, prev_radius)
                publish_cup(detected=True)

                try:
                    new_time_left = read_time_left()
                except Exception as e:
                    print(f"Error reading prediction data: {e}")
                    new_time_left = time_left  # Keep previous value if error occurs
                if new_time_left == time_left:
                    time_left = time_left - 1
                else:
                    time_left = new_time_left
                if time_left < 0:
                    time_left = 0
                print(f"Time left: {time_left} seconds")

                oled_display.draw_lines([
                    f"Temp: {prev_temp:.1f}C",
                    f"Weight: {prev_weight:.0f}g",
                    f"Time Left: {time_left//60:.0f}:{time_left%60:.0f}"
                ])

            time.sleep(1)
            print("cup not detected")
            oled_display.show_text("No cup detected")
            publish_cup(detected=False)
            
    except KeyboardInterrupt:
        print("\nStopping...")
    except Exception as e:
        print(f"Error: {e}")
    finally:
        # Cleanup
        client.loop_stop()
        client.disconnect()
        temp_sensor.close()
        distance_sensor.close()
        print("Disconnected and cleaned up")

if __name__ == "__main__":
    main() 