# mqtt_sender.py
import paho.mqtt.client as mqtt

BROKER_IP = "45.55.48.229"
TOPIC = "mugshot/2/1/"

client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
client.connect(BROKER_IP, 1883, 60)

print("Type and send a message to the broker")

while True:
    msg = input("Message: ")
    client.publish(TOPIC, msg)
    print("Sent!")
