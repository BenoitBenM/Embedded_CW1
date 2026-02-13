CREATE TABLE IF NOT EXISTS User (
    user_id        BIGINT PRIMARY KEY AUTO_INCREMENT,
    username       VARCHAR(50) UNIQUE NOT NULL,
    password_hash  VARCHAR(255) NOT NULL,
    status         ENUM('active','inactive') DEFAULT 'active',
    created_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS Device (
    device_id       BIGINT PRIMARY KEY AUTO_INCREMENT,
    serial_number   VARCHAR(100) UNIQUE NOT NULL,
    user_id         BIGINT,
    FOREIGN KEY (user_id) REFERENCES User(user_id)
);


CREATE TABLE IF NOT EXISTS TemperatureReadings (
    reading_id     BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id        BIGINT,
    device_id      BIGINT NOT NULL,
    temperature    DECIMAL(5,2) NOT NULL,
    weight         DECIMAL(6,2) NOT NULL,
    measured_at    TIMESTAMP NOT NULL,
    FOREIGN KEY (user_id) REFERENCES User(user_id),
    FOREIGN KEY (device_id) REFERENCES Device(device_id)
);


#CREATE INDEX idx_user_timestamp ON TemperatureReadings(user_id, measured_at);


CREATE TABLE IF NOT EXISTS UserPreferences (
    user_id             BIGINT PRIMARY KEY,
    default_name        VARCHAR(50),
    default_cup_weight  DECIMAL(6,2) DEFAULT 300.00,
    temperature_preference DECIMAL(5,2),
    temperature_unit    ENUM('C','F') DEFAULT 'C',
    FOREIGN KEY (user_id) REFERENCES User(user_id)
);



CREATE TABLE IF NOT EXISTS UserUsageLogs (
    log_id      BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id     BIGINT NOT NULL,
    device_id   BIGINT NOT NULL,
    action      ENUM('place_cup', 'pickup_cup') NOT NULL,
    happened_at TIMESTAMP NOT NULL,
    FOREIGN KEY (user_id) REFERENCES User(user_id),
    FOREIGN KEY (device_id) REFERENCES Device(device_id)
);


#CREATE INDEX idx_user_action_time ON UserUsageLogs(user_id, action, happened_at);