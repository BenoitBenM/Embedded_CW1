import paho.mqtt.client as mqtt
import json
import re
from datetime import datetime
import database_wrapper

BROKER_IP = "45.55.48.229"
BROKER_PORT = 1883
TOPIC = "mugshot/#"

db = database_wrapper.DBWrapper()

# Regex patterns with capture groups for device_id
CUP_DETECTION_PATTERN = re.compile(r"mugshot/(\d+)/cup_detection")
READINGS_PATTERN = re.compile(r"mugshot/(\d+)/readings")


def on_connect(client, userdata, flags, reason_code, properties):
    print(f"Connected to broker with result: {reason_code}")
    client.subscribe(TOPIC)
    print(f"Subscribed to {TOPIC}")


def on_message(client, userdata, msg):
    topic = msg.topic
    try:
        payload = msg.payload.decode()
        data = json.loads(payload)
    except json.JSONDecodeError as e:
        print(f"Invalid JSON on {topic}: {e}")
        return
    except Exception as e:
        print(f"Error decoding message on {topic}: {e}")
        return

    # Handle cup detection messages
    cup_match = CUP_DETECTION_PATTERN.match(topic)
    if cup_match:
        device_id = int(cup_match.group(1))
        handle_cup_detection(device_id, data)
        return

    # Handle temperature/weight readings
    readings_match = READINGS_PATTERN.match(topic)
    if readings_match:
        device_id = int(readings_match.group(1))
        handle_readings(device_id, data)
        return

    print(f"Unhandled topic: {topic}")


def handle_cup_detection(device_id, data):
    cup_detected = data.get("cup_detected")
    timestamp = data.get("timestamp")

    if cup_detected is None:
        print(f"Device {device_id}: Missing cup_detected field")
        return

    # Auto-register device if it doesn't exist
    if not db.device_exists(device_id):
        db.add_device(device_id)
        print(f"Device {device_id}: Auto-registered new device")

    # Determine action based on cup state
    action = "place_cup" if cup_detected else "pickup_cup"

    # Parse timestamp or use current time
    if timestamp:
        try:
            happened_at = datetime.fromisoformat(timestamp)
        except ValueError:
            happened_at = datetime.now()
    else:
        happened_at = datetime.now()

    # Get user_id for this device (may be None if unassigned)
    user_id = db.get_user_id_for_device(device_id)

    if user_id:
        db.log_user_usage(user_id, device_id, action, happened_at)
        print(f"Device {device_id}: Logged {action} for user {user_id}")
    else:
        print(f"Device {device_id}: {action} (no user assigned)")


def handle_readings(device_id, data):
    temperature = data.get("temperature")
    weight = data.get("weight")
    timestamp = data.get("timestamp")

    if temperature is None or weight is None:
        print(f"Device {device_id}: Missing temperature or weight field")
        return

    # Auto-register device if it doesn't exist
    if not db.device_exists(device_id):
        db.add_device(device_id)
        print(f"Device {device_id}: Auto-registered new device")

    # Parse timestamp or use current time
    if timestamp:
        try:
            measured_at = datetime.fromisoformat(timestamp)
        except ValueError:
            measured_at = datetime.now()
    else:
        measured_at = datetime.now()

    db.log_reading(device_id, temperature, weight, measured_at)
    print(f"Device {device_id}: Logged reading - {temperature}C, {weight}g")


def main():
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_message = on_message

    print(f"Connecting to {BROKER_IP}:{BROKER_PORT}...")
    client.connect(BROKER_IP, BROKER_PORT, 60)

    print("Listening for messages...")
    client.loop_forever()


if __name__ == "__main__":
    main()
