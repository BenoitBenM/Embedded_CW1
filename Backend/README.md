# Backend

The backend uses MQTT to receive data and respond with predictions. The backend is also used to log all data received in a local MySQL database. That data can then be fetched by the mobile application in order to authorise user login or load user preference data.

The backend can be run using ```python3 backend.py```, or with any other potential method of running that python file.

Note that you will need a mysql database to be installed with the same schema as the one used for MugsHot. To initialise a new SQL database with the same tables, use Misc/schema_initialisation.sql.

## MQTT

A VM on the cloud is used to host the broker to ensure that our product has its own private broker managed only by us. The topic used for all communication starts with "mugshot". There is a separate topic for each device (to ensure that each of the pis used in production have their own channel to send messages through). The backend uses MQTT for user authorisation, passwords are hashed during to ensure that they remain private and to protect users from hackers. The channel for each MugsHot device is primarily used by the device itself to send sensor data, although the backend also uses it to send predictions back to the device.

Manual testing of sending information to the backend and seeing how it is processed can be done using the Misc/broker_test_send.py file.

## Using MySQL

database_wrapper.py is a library that acts as a wrapper around the python mysql connector module, it defines a class which contains methods that allow easy access to commonly used MySQL queries for the specific purposes of the coffee cup detector.

Some methods such as ```get_users()``` are not used in production, but were initially useful for testing the capabilities of the MySQL database. This does not impose any security risks since these methods are not exposed to backend.py and database_wrapper.py is only used within backend.py.

