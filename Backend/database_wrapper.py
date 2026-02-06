import mysql.connector
import os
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
            database=db_name
        )

    def get_users(self):
        my_cursor = self.db.cursor()
        my_cursor.execute("SELECT * FROM User")
        for x in my_cursor:
            print(x)

    def user_exists(self, user_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "SELECT 1 FROM User WHERE id = %s",
            (user_id,)
        )
        return my_cursor.fetchone() is not None

    def add_user(self, username, password):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "INSERT INTO User (username, password_hash) VALUES (%s, %s)",
            (username, password)
        )
        self.db.commit()
        for x in my_cursor:
            print(x)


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
            "SELECT * FROM UserPreferences WHERE user_id = %s",
            (user_id,)
        )
        for x in my_cursor:
            print(x)

        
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
    
    def add_device(self, device_id):
        my_cursor = self.db.cursor()
        my_cursor.execute(
            "INSERT INTO Device (device_id) VALUES (%s)",
            (device_id,)
        )
        self.db.commit()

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