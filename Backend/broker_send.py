# mqtt_sender.py
import paho.mqtt.client as mqtt
from datetime import datetime
import json
import time
BROKER_IP = "45.55.48.229"
TOPIC = "mugshot/000001/readings"

client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
client.connect(BROKER_IP, 1883, 60)

readings = {
    "temperature": 80,
    "cup_radius":36,
    "weight": 500,
    "timestamp": datetime.now().isoformat()
}
msg = json.dumps(readings)

client.publish(TOPIC, msg)
print("Sent!")
