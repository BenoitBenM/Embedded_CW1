# Database Schema

## User Table

### Attributes

- User ID
- Username
- Password (as a hash)
- Created at (timestamp)
- Updated at (timestamp)

### Sql Schema

```sql
CREATE TABLE User (
    user_id        BIGINT PRIMARY KEY AUTO_INCREMENT,
    username       VARCHAR(50) UNIQUE NOT NULL,
    password_hash  VARCHAR(255) NOT NULL,
    status         ENUM('active','inactive') DEFAULT 'active',
    created_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);
```

## Device Table

### Attributes

- Device ID
- User ID

### SQL Schema

```sql
CREATE TABLE Device (
    device_id       BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id         BIGINT NOT NULL,
    FOREIGN KEY (user_id) REFERENCES User(user_id)
);
```


## Temperature Readings Table

### Attributes

- Reading ID
- device ID
- User ID
- Temperature (floating point, celsius)
- Weight (floating point)
- Measured at (timestamp)

### SQL Schema

```sql
CREATE TABLE TemperatureReadings (
    reading_id     BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id        BIGINT NOT NULL,
    device_id      BIGINT NOT NULL,
    temperature    DECIMAL(5,2) NOT NULL,
    weight         DECIMAL(6,2) NOT NULL,
    measured_at    TIMESTAMP NOT NULL,
    FOREIGN KEY (user_id) REFERENCES User(user_id),
    FOREIGN KEY (device_id) REFERENCES Device(device_id)
);
CREATE INDEX idx_user_timestamp ON TemperatureReadings(user_id, measured_at);
```

## User preferences

### Attributes

- User ID
- Name (optional)
- Cup weight (measured in grams, default of 300)
- Cup temperature preference
- Temperature unit preference (default is Celsius, all other temperature units in the backend are stored as celsius)

### SQL Schema

```sql
CREATE TABLE UserPreferences (
    user_id             BIGINT PRIMARY KEY,
    default_name        VARCHAR(50),
    default_cup_weight  DECIMAL(6,2) DEFAULT 300.00,
    temperature_preference DECIMAL(5,2),
    temperature_unit    ENUM('C','F') DEFAULT 'C',
    FOREIGN KEY (user_id) REFERENCES User(user_id)
);
```

## User usage logs

### Attributes

- Log ID
- User ID
- Device ID
- Action ('place_cup', 'pickup_cup')
- Happened at (timestamp)

### SQL Schema

```sql
CREATE TABLE UserUsageLogs (
    log_id      BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id     BIGINT NOT NULL,
    device_id   BIGINT NOT NULL,
    action      ENUM('place_cup', 'pickup_cup') NOT NULL,
    happened_at TIMESTAMP NOT NULL,
    FOREIGN KEY (user_id) REFERENCES User(user_id),
    FOREIGN KEY (device_id) REFERENCES Device(device_id)
);

-- Index for faster usage log queries
CREATE INDEX idx_user_action_time ON UserUsageLogs(user_id, action, happened_at);
```