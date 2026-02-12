import mysql.connector
import os
import bcrypt
from dotenv import load_dotenv
from datetime import datetime


class DBWrapper:
    def __init__(self, user="root", pwd=None, db_name="cup_observer"):
        if pwd == None:
            load_dotenv()
            password = os.getenv('DB_PASS')
        else:
            password = pwd

        self.db = mysql.connector.connect(
            user=user,
            password=password,
            database=db_name,
            autocommit=True
        )

    def get_users(self):
        my_cursor = self.db.cursor()
        my_cursor.execute("SELECT * FROM User")
        for x in my_cursor:
            print(x)

    def user_exists(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT 1 FROM User WHERE user_id = %s",
            (user_id,)
        )
        return my_cursor.fetchone() is not None

    def username_exists(self, username):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT 1 FROM User WHERE username = %s",
            (username,)
        )
        return my_cursor.fetchone() is not None

    def add_user(self, username, password):
        password_hash = bcrypt.hashpw(password.encode('utf-8'), bcrypt.gensalt())
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "INSERT INTO User (username, password_hash) VALUES (%s, %s)",
            (username, password_hash.decode('utf-8'))
        )
        self.db.commit()
        user_id = my_cursor.lastrowid
        self.create_default_preferences(user_id)
        return user_id

    def get_user_by_username(self, username):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT user_id, password_hash FROM User WHERE username = %s",
            (username,)
        )
        return my_cursor.fetchone()

    def verify_password(self, plain_password, hashed_password):
        return bcrypt.checkpw(
            plain_password.encode('utf-8'),
            hashed_password.encode('utf-8')
        )


    def log_reading(self, device_id, temp, weight, measured_at):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "INSERT INTO TemperatureReadings (device_id, temperature, weight, measured_at) VALUES (%s, %s, %s, %s)",
            (device_id, temp, weight, measured_at)
        )
        self.db.commit()
        for x in my_cursor:
            print(x)

    def get_user_readings(self, user_id, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT * FROM TemperatureReadings WHERE user_id=%s AND device_id=%s",
            (user_id, device_id)
        )
        for x in my_cursor:
            print(x)

    def update_user_cup_weight(self, user_id, cup_weight):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "UPDATE UserPreferences SET default_cup_weight = %s WHERE user_id = %s",
            (cup_weight, user_id)
        )
        self.db.commit()
        for x in my_cursor:
            print(x)

    def update_user_temp_pref(self, user_id, temp_pref):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "UPDATE UserPreferences SET temperature_preference = %s WHERE user_id = %s",
            (temp_pref, user_id)
        )
        self.db.commit()
        for x in my_cursor:
            print(x)

    def update_user_temp_unit(self, user_id, temp_unit):
        my_cursor = self.db.cursor()
        if temp_unit == 'C' or temp_unit == 'F':
            my_cursor.execute(
                "UPDATE UserPreferences SET temperature_unit = %s WHERE user_id = %s",
                (temp_unit, user_id)
            )
            self.db.commit()
            for x in my_cursor:
                print(x)

    def get_user_preferences(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT default_cup_weight, temperature_preference, temperature_unit FROM UserPreferences WHERE user_id = %s",
            (user_id,)
        )
        row = my_cursor.fetchone()
        if row:
            return {
                'cup_weight': float(row[0]) if row[0] is not None else 300.0,
                'target_temp': float(row[1]) if row[1] is not None else 65.0,
                'temp_unit': row[2] if row[2] is not None else 'C',
            }
        return None

    def create_default_preferences(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "INSERT INTO UserPreferences (user_id, default_cup_weight, temperature_preference, temperature_unit) VALUES (%s, 300.00, 65.00, 'C')",
            (user_id,)
        )
        self.db.commit()

        
    def log_user_usage(self, user_id, device_id, action, happened_at):
        if action == 'place_cup' or action == 'pickup_cup':
            my_cursor = self.db.cursor()
            my_cursor.execute(
                "INSERT INTO UserUsageLogs (user_id, device_id, action, happened_at) VALUES (%s, %s, %s, %s)",
                (user_id, device_id, action, happened_at)
            )
            self.db.commit()

            for x in my_cursor:
                print(x)

    def get_user_logs(self, user_id):
        my_cursor = self.db.cursor()

        my_cursor.execute(
            "SELECT * FROM UserUsageLogs WHERE user_id=%s",
            (user_id,)
        )

        for x in my_cursor:
            print(x)

    def device_exists(self, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT 1 FROM Device WHERE device_id = %s",
            (device_id,)
        )
        return my_cursor.fetchone() is not None

    def add_device(self, device_id, serial_number=None):
        my_cursor = self.db.cursor()
        if serial_number:
            my_cursor.execute(
                "INSERT INTO Device (device_id, serial_number) VALUES (%s, %s)",
                (device_id, serial_number)
            )
        else:
            my_cursor.execute(
                "INSERT INTO Device (device_id, serial_number) VALUES (%s, %s)",
                (device_id, str(device_id))
            )
        self.db.commit()

    def get_device_by_serial(self, serial_number):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT device_id, user_id FROM Device WHERE serial_number = %s",
            (serial_number,)
        )
        return my_cursor.fetchone()
    
    def get_serial_by_device(self, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT serial_number FROM Device WHERE device_id = %s",
            (device_id,)
        )
        result = my_cursor.fetchone()
        return result[0] if result else None


    def link_device_to_user(self, device_id, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "UPDATE Device SET user_id = %s WHERE device_id = %s",
            (user_id, device_id)
        )
        self.db.commit()

    def get_devices_for_user(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT device_id FROM Device WHERE user_id = %s",
            (user_id,)
        )
        return [row[0] for row in my_cursor.fetchall()]

    def get_user_from_device_id(self, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT user_id FROM Device WHERE device_id = %s",
            (device_id,)
        )
        result = my_cursor.fetchone()
        return result[0] if result else None


    def get_serials_for_user(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT serial_number FROM Device WHERE user_id = %s",
            (user_id,)
        )
        return [row[0] for row in my_cursor.fetchall()]

    def get_user_id_for_device(self, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT user_id FROM Device WHERE device_id = %s",
            (device_id,)
        )
        result = my_cursor.fetchone()
        return result[0] if result else None


if __name__ == "__main__":
    measured_at = datetime.now()
    db_wrapper = DBWrapper()
    db_wrapper.get_users()
    print("\n" * 3)
    db_wrapper.get_user_readings(5, 1)