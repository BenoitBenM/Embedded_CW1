import paho.mqtt.client as mqtt
import json
import re
from datetime import datetime
import database_wrapper
import math
BROKER_IP = "45.55.48.229"
BROKER_PORT = 1883
TOPIC = "mugshot/#"

db = database_wrapper.DBWrapper()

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
    except:
        print(f"Message: {payload}")
        return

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

    # Handle cup detection messages
    cup_match = CUP_DETECTION_PATTERN.match(topic)
    if cup_match:
        serial = cup_match.group(1)
        if serial == "auth":
            return
        device_id = resolve_device(serial)
        if device_id is None:
            print(f"Device serial '{serial}': not registered, ignoring cup_detection")
            return
        handle_cup_detection(device_id, data)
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
    room_temp_c=20.0,
    surface_area_m2=0.03,   # typical mug
    h=10.0                  # W/(m^2*K), still air
):
    """
    Estimate cooling time using Newton's law of cooling with physical parameters.
    """

    c = 4186  # J/(kg*K) for water

    if target_temp_c <= room_temp_c:
        raise ValueError("Target temperature must be above room temperature.")

    k = (h * surface_area_m2) / (mass_kg * c)

    numerator = initial_temp_c - room_temp_c
    denominator = target_temp_c - room_temp_c

    time_seconds = (1 / k) * math.log(numerator / denominator)
    return time_seconds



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
    user_id = db.get_user_from_device_id(device_id)
    prefs = db.get_user_preferences(user_id)
    if prefs:
        target_temp = prefs['target_temp']
        cup_weight = prefs['cup_weight']
        liquid_weight = weight - cup_weight
        time_remaining = coffee_cool_time_physics(liquid_weight / 1000, target_temp, temperature)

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
        send_predicted_time(time_remaining, target_temp, timestamp, device_id, client)
        print(F"Estimated time remaining (s): " + str(time_remaining))
        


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
