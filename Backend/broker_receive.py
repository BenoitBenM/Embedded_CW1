# mqtt_receiver.py
import paho.mqtt.client as mqtt

BROKER_IP = "localhost"
TOPIC = "test/chat"

def on_message(client, userdata, msg):
    message = msg.payload.decode()
    print(f"Message received on {msg.topic}: {message}")

client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
client.connect(BROKER_IP, 1883, 60)

client.subscribe(TOPIC)
client.on_message = on_message

print("🟢 Listening for messages...")
client.loop_forever()
