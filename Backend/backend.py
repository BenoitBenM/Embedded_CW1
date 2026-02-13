import paho.mqtt.client as mqtt
import json
import re
from collections import deque
from datetime import datetime
import database_wrapper
import time
import math
BROKER_IP = "45.55.48.229"
BROKER_PORT = 1883
TOPIC = "mugshot/#"

db = database_wrapper.DBWrapper()

# Track last prediction time per device for throttling (max once per 60s)
last_prediction_time = {}

# Rolling averages for weight and cup_radius per device (smooths load cell jitter)
SENSOR_AVG_WINDOW = 10
device_sensor_buffers = {}  # device_id -> {"weight": deque, "cup_radius": deque}

# Regex patterns — capture group matches the serial number (alphanumeric)
CUP_DETECTION_PATTERN = re.compile(r"mugshot/([^/]+)/cup_detection")
READINGS_PATTERN = re.compile(r"mugshot/([^/]+)/readings")

# Auth topic patterns
AUTH_SIGNUP_PATTERN = re.compile(r"mugshot/auth/signup")
AUTH_LOGIN_PATTERN = re.compile(r"mugshot/auth/login")
AUTH_LINK_DEVICE_PATTERN = re.compile(r"mugshot/auth/link_device")
AUTH_SAVE_PREFS_PATTERN = re.compile(r"mugshot/auth/save_preferences")
AUTH_GET_PREFS_PATTERN = re.compile(r"mugshot/auth/get_preferences")


def on_connect(client, userdata, flags, reason_code, properties):
    print(f"Connected to broker with result: {reason_code}")
    client.subscribe(TOPIC)
    print(f"Subscribed to {TOPIC}")


def publish_auth_response(client, request_id, response_data):
    topic = f"mugshot/auth/response/{request_id}"
    client.publish(topic, json.dumps(response_data))
    print(f"Auth response published to {topic}: {response_data.get('success')}")


def resolve_device(serial):
    """Look up device_id from serial number. Returns device_id or None."""
    row = db.get_device_by_serial(serial)
    if row:
        return row[0]  # device_id
    return None


def on_message(client, userdata, msg):
    topic = msg.topic
    try:
        payload = msg.payload.decode()
        data = json.loads(payload)
        print(payload)
    

        # Handle auth messages first
        if AUTH_SIGNUP_PATTERN.match(topic):
            handle_signup(client, data)
            return

        if AUTH_LOGIN_PATTERN.match(topic):
            handle_login(client, data)
            return

        if AUTH_LINK_DEVICE_PATTERN.match(topic):
            handle_link_device(client, data)
            return

        if AUTH_SAVE_PREFS_PATTERN.match(topic):
            handle_save_preferences(client, data)
            return

        if AUTH_GET_PREFS_PATTERN.match(topic):
            handle_get_preferences(client, data)
            return

        # Ignore auth response messages (published by this server)
        if topic.startswith("mugshot/auth/response/"):
            return

        # Handle temperature/weight readings
        readings_match = READINGS_PATTERN.match(topic)
        if readings_match:
            serial = readings_match.group(1)
            if serial == "auth":
                return
            device_id = resolve_device(serial)
            if device_id is None:
                print(f"Device serial '{serial}': not registered, ignoring readings")
                return
            handle_readings(device_id, data, client)
            return

        print(f"Unhandled topic: {topic}")
    
    except:
        print(f"Message: {payload}")
        return


def handle_signup(client, data):
    username = data.get("username")
    password = data.get("password")
    request_id = data.get("request_id")

    if not all([username, password, request_id]):
        if request_id:
            publish_auth_response(client, request_id, {
                "success": False,
                "message": "Missing username, password, or request_id"
            })
        return

    if db.username_exists(username):
        publish_auth_response(client, request_id, {
            "success": False,
            "message": "Username already taken"
        })
        return

    try:
        user_id = db.add_user(username, password)
        publish_auth_response(client, request_id, {
            "success": True,
            "message": "Account created successfully",
            "user_id": user_id
        })
        print(f"Auth: New user registered - {username} (id: {user_id})")
    except Exception as e:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": f"Registration failed: {str(e)}"
        })


def handle_login(client, data):
    username = data.get("username")
    password = data.get("password")
    request_id = data.get("request_id")

    if not all([username, password, request_id]):
        if request_id:
            publish_auth_response(client, request_id, {
                "success": False,
                "message": "Missing username, password, or request_id"
            })
        return

    user_row = db.get_user_by_username(username)
    if not user_row:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": "Invalid username or password"
        })
        return

    user_id, password_hash = user_row

    if not db.verify_password(password, password_hash):
        publish_auth_response(client, request_id, {
            "success": False,
            "message": "Invalid username or password"
        })
        return

    # Return serial numbers alongside device_ids so the app can subscribe to topics
    device_ids = db.get_devices_for_user(user_id)
    device_serials = db.get_serials_for_user(user_id)
    publish_auth_response(client, request_id, {
        "success": True,
        "message": "Login successful",
        "user_id": user_id,
        "device_ids": device_ids,
        "device_serials": device_serials
    })
    print(f"Auth: User logged in - {username} (id: {user_id})")


def handle_link_device(client, data):
    user_id = data.get("user_id")
    device_serial = data.get("device_serial")
    request_id = data.get("request_id")

    if not all([user_id, device_serial, request_id]):
        if request_id:
            publish_auth_response(client, request_id, {
                "success": False,
                "message": "Missing user_id, device_serial, or request_id"
            })
        return

    device_row = db.get_device_by_serial(device_serial)
    if not device_row:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": "Device not found. Check the serial number."
        })
        return

    device_id, existing_user_id = device_row

    if existing_user_id is not None and existing_user_id != user_id:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": "Device is already linked to another account"
        })
        return

    try:
        db.link_device_to_user(device_id, user_id)
        publish_auth_response(client, request_id, {
            "success": True,
            "message": "Device linked successfully",
            "device_id": device_id,
            "device_serial": device_serial
        })
        print(f"Auth: Device {device_id} (serial: {device_serial}) linked to user {user_id}")
    except Exception as e:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": f"Failed to link device: {str(e)}"
        })


def handle_save_preferences(client, data):
    user_id = data.get("user_id")
    request_id = data.get("request_id")
    target_temp = data.get("target_temp")
    cup_weight = data.get("cup_weight")
    temp_unit = data.get("temp_unit")

    if not all([user_id, request_id]):
        if request_id:
            publish_auth_response(client, request_id, {
                "success": False,
                "message": "Missing user_id or request_id"
            })
        return

    try:
        if target_temp is not None:
            db.update_user_temp_pref(user_id, target_temp)
        if cup_weight is not None:
            db.update_user_cup_weight(user_id, cup_weight)
        if temp_unit is not None:
            db.update_user_temp_unit(user_id, temp_unit)

        publish_auth_response(client, request_id, {
            "success": True,
            "message": "Preferences saved"
        })
        print(f"Auth: Preferences saved for user {user_id}")
    except Exception as e:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": f"Failed to save preferences: {str(e)}"
        })


def handle_get_preferences(client, data):
    user_id = data.get("user_id")
    request_id = data.get("request_id")

    if not all([user_id, request_id]):
        if request_id:
            publish_auth_response(client, request_id, {
                "success": False,
                "message": "Missing user_id or request_id"
            })
        return

    try:
        prefs = db.get_user_preferences(user_id)
        if prefs is None:
            db.create_default_preferences(user_id)
            prefs = db.get_user_preferences(user_id)

        publish_auth_response(client, request_id, {
            "success": True,
            "preferences": prefs
        })
        print(f"Auth: Preferences loaded for user {user_id}")
    except Exception as e:
        publish_auth_response(client, request_id, {
            "success": False,
            "message": f"Failed to load preferences: {str(e)}"
        })


def handle_cup_detection(device_id, data):
    cup_detected = data.get("cup_detected")
    timestamp = data.get("timestamp")

    if cup_detected is None:
        print(f"Device {device_id}: Missing cup_detected field")
        return

    action = "place_cup" if cup_detected else "pickup_cup"

    if timestamp:
        try:
            happened_at = datetime.fromisoformat(timestamp)
        except ValueError:
            happened_at = datetime.now()
    else:
        happened_at = datetime.now()

    user_id = db.get_user_id_for_device(device_id)

    if user_id:
        db.log_user_usage(user_id, device_id, action, happened_at)
        #print(f"Device {device_id}: Logged {action} for user {user_id}")
    else:
        print(f"Device {device_id}: {action} (no user assigned)")



def coffee_cool_time_physics(
    mass_kg,
    target_temp_c,
    initial_temp_c,
    cup_radius_mm,
    room_temp_c=22.0,
    h=28                  # W/(m^2*K), still air
):
    """
    Estimate cooling time using Newton's law of cooling with physical parameters.
    """
    height = (mass_kg / 1000) / (math.pi * ((cup_radius_mm/1000) ** 2))
    surface_area_m2 = math.pi * ((cup_radius_mm / 1000) ** 2) + 2 * math.pi * height * (cup_radius_mm / 1000)
    c = 4186  # J/(kg*K) for water

    if target_temp_c < room_temp_c:
        raise ValueError("Target temperature must be above room temperature.")

    k = (h * surface_area_m2) / (mass_kg * c)

    numerator = initial_temp_c - room_temp_c
    denominator = target_temp_c - room_temp_c

    time_seconds = (1 / k) * math.log(numerator / denominator)
    if time_seconds < 0:
        return 0
    return int(time_seconds)



def send_predicted_time(predicted_time, target_temp, timestamp, device_id, client):
    topic = f"mugshot/{device_id}/predictions"
    msg = {
    "time_remaining":predicted_time,
    "target_temp": target_temp,
    "timestamp": timestamp
    }

    payload = json.dumps(msg)  # convert dict → JSON string
    client.publish(topic, payload)

def handle_readings(device_id, data, client):
    temperature = data.get("temperature")
    weight = data.get("weight")
    timestamp = data.get("timestamp")
    cup_radius = data.get("cup_radius")

    # Update rolling average buffers for this device
    if device_id not in device_sensor_buffers:
        device_sensor_buffers[device_id] = {
            "weight": deque(maxlen=SENSOR_AVG_WINDOW),
            "cup_radius": deque(maxlen=SENSOR_AVG_WINDOW),
        }
    buf = device_sensor_buffers[device_id]
    if weight is not None:
        buf["weight"].append(weight)
    if cup_radius is not None:
        buf["cup_radius"].append(cup_radius)

    avg_weight = sum(buf["weight"]) / len(buf["weight"]) if buf["weight"] else weight
    avg_radius = sum(buf["cup_radius"]) / len(buf["cup_radius"]) if buf["cup_radius"] else cup_radius

    user_id = db.get_user_from_device_id(device_id)
    prefs = db.get_user_preferences(user_id)
    if prefs:
        target_temp = prefs['target_temp']
        cup_weight = prefs['cup_weight']
        liquid_weight = avg_weight - cup_weight
        time_remaining = coffee_cool_time_physics(liquid_weight / 1000, target_temp, temperature, avg_radius)

        if temperature is None or weight is None:
            print(f"Device {device_id}: Missing temperature or weight field")
            return

        if timestamp:
            try:
                measured_at = datetime.fromisoformat(timestamp)
            except ValueError:
                measured_at = datetime.now()
        else:
            measured_at = datetime.now()

        db.log_reading(device_id, temperature, weight, measured_at)
        print(f"Device {device_id}: Logged reading - {temperature}C, {weight}g")

        now = time.time()
        last_sent = last_prediction_time.get(device_id, 0)
        if now - last_sent >= 6:
            device_serial = db.get_serial_by_device(device_id)
            send_predicted_time(time_remaining, target_temp, timestamp, device_serial, client)
            last_prediction_time[device_id] = now
            print(f"Estimated time remaining (s): {time_remaining}")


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