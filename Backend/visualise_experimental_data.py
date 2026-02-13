import mysql.connector
import matplotlib.pyplot as plt
from datetime import datetime

# ---------- Database connection ----------
conn = mysql.connector.connect(
    host="localhost",      # or the machine IP if remote
    user="root",
    password="yazool921",
    database="cup_observer"
)

cursor = conn.cursor()

query = """
SELECT temperature, measured_at
FROM TemperatureReadings
WHERE reading_id > 1320 AND reading_id < 2052;
"""

cursor.execute(query)

results = cursor.fetchall()

cursor.close()
conn.close()

# ---------- Split into X and Y ----------
temperatures = []
timestamps = []

for temp, ts in results:
    temperatures.append(temp)
    timestamps.append(ts)

# ---------- Plot ----------
plt.figure(figsize=(10, 5))
plt.plot(timestamps, temperatures, marker='o')
plt.xlabel("Time")
plt.ylabel("Temperature (°C)")
plt.title("Temperature Readings Over Time")
plt.grid(True)
plt.tight_layout()
plt.show()
