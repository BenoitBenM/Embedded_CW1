import mysql.connector
import os
from dotenv import load_dotenv

load_dotenv()

db_password = os.getenv('DB_PASS')

db = mysql.connector.connect(
    user="root",
    password=db_password,
    database="cup_observer"
)

my_cursor = db.cursor()

my_cursor.execute("DESCRIBE users")

for x in my_cursor:
    print(x)