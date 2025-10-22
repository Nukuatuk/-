CREATE TABLE Airports (
    airport_id SERIAL PRIMARY KEY,
    airport_name TEXT NOT NULL UNIQUE,
    airport_address TEXT NOT NULL,
    airport_code VARCHAR(3) NOT NULL UNIQUE,
    timezone VARCHAR(10) DEFAULT 'UTC',
    is_active BOOLEAN DEFAULT TRUE,
    CHECK (char_length(airport_code) = 3)
);

CREATE TABLE Positions (
    position_id SERIAL PRIMARY KEY,
    position_name TEXT NOT NULL UNIQUE,
    salary_min DECIMAL(10,2) DEFAULT 30000.00,
    salary_max DECIMAL(10,2) DEFAULT 200000.00,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CHECK (salary_max >= salary_min)
);

CREATE TABLE Services (
    service_id SERIAL PRIMARY KEY,
    service_name TEXT NOT NULL UNIQUE,
    is_critical BOOLEAN DEFAULT FALSE
);

CREATE TABLE Aircrafts (
    aircraft_id SERIAL PRIMARY KEY,
    aircraft_name TEXT NOT NULL,
    airport_id INTEGER NOT NULL,
    manufacture_year INTEGER NOT NULL,
    max_passengers INTEGER DEFAULT 180,
    status VARCHAR(20) DEFAULT 'active',
    last_maintenance DATE DEFAULT CURRENT_DATE,
    FOREIGN KEY (airport_id) REFERENCES Airports(airport_id) ON DELETE CASCADE,
    CHECK (manufacture_year >= 1990 AND manufacture_year <= EXTRACT(YEAR FROM CURRENT_DATE)),
    CHECK (max_passengers BETWEEN 1 AND 1000)
);

CREATE TABLE Crews (
    crew_id SERIAL PRIMARY KEY,
    crew_name TEXT NOT NULL UNIQUE,
    created_date DATE DEFAULT CURRENT_DATE,
    is_active BOOLEAN DEFAULT TRUE
);

CREATE TABLE Personal (
    personal_id SERIAL PRIMARY KEY,
    full_name TEXT NOT NULL,
    email VARCHAR(100) UNIQUE,
    airport_id INTEGER NOT NULL,
    position_id INTEGER NOT NULL,
    crew_id INTEGER,
    service_id INTEGER NOT NULL,
    hire_date DATE DEFAULT CURRENT_DATE,
    salary DECIMAL(10,2) DEFAULT 50000.00,
    is_active BOOLEAN DEFAULT TRUE,
    FOREIGN KEY (airport_id) REFERENCES Airports(airport_id) ON DELETE RESTRICT,
    FOREIGN KEY (position_id) REFERENCES Positions(position_id) ON DELETE CASCADE,
    FOREIGN KEY (crew_id) REFERENCES Crews(crew_id) ON DELETE SET NULL,
    FOREIGN KEY (service_id) REFERENCES Services(service_id) ON DELETE CASCADE,
    CHECK (salary >= 30000.00)
);

CREATE TABLE Routes (
    route_id SERIAL PRIMARY KEY,
    route_code VARCHAR(10) UNIQUE NOT NULL,
    airport_id_start INTEGER NOT NULL,
    airport_id_end INTEGER NOT NULL,
    flight_time INTERVAL NOT NULL,
    aircraft_airport_id INTEGER NOT NULL,
    aircraft_id INTEGER NOT NULL,
    time_start TIMESTAMP NOT NULL,
    time_end TIMESTAMP NOT NULL,
    base_price DECIMAL(10,2) DEFAULT 10000.00,
    status VARCHAR(20) DEFAULT 'scheduled',
    FOREIGN KEY (airport_id_start) REFERENCES Airports(airport_id),
    FOREIGN KEY (airport_id_end) REFERENCES Airports(airport_id),
    FOREIGN KEY (aircraft_airport_id) REFERENCES Airports(airport_id),
    FOREIGN KEY (aircraft_id) REFERENCES Aircrafts(aircraft_id) ON DELETE CASCADE,
    CHECK (airport_id_start != airport_id_end),
    CHECK (time_end > time_start)
);

CREATE INDEX idx_personal_airport_id ON Personal(airport_id);
CREATE INDEX idx_personal_position_id ON Personal(position_id);
CREATE INDEX idx_personal_crew_id ON Personal(crew_id);
CREATE INDEX idx_routes_airport_start ON Routes(airport_id_start);
CREATE INDEX idx_routes_airport_end ON Routes(airport_id_end);
CREATE INDEX idx_routes_time_start ON Routes(time_start);
CREATE INDEX idx_aircrafts_airport_id ON Aircrafts(airport_id);
CREATE UNIQUE INDEX idx_airports_code ON Airports(airport_code);
CREATE INDEX idx_personal_email ON Personal(email);

-- ПРЕДСТАВЛЕНИЯ (VIEW)

-- 1. Представление по одной таблице: активные сотрудники
CREATE VIEW active_personal_view AS
SELECT 
    personal_id,
    full_name,
    email,
    hire_date,
    salary
FROM Personal
WHERE is_active = TRUE;

-- 2. Представление по нескольким таблицам: детальная информация о сотрудниках
CREATE VIEW personal_details_view AS
SELECT 
    p.personal_id,
    p.full_name,
    p.email,
    p.salary,
    a.airport_name,
    pos.position_name,
    c.crew_name,
    s.service_name,
    p.hire_date
FROM Personal p
JOIN Airports a ON p.airport_id = a.airport_id
JOIN Positions pos ON p.position_id = pos.position_id
LEFT JOIN Crews c ON p.crew_id = c.crew_id
JOIN Services s ON p.service_id = s.service_id
WHERE p.is_active = TRUE AND a.is_active = TRUE;

-- 3. Представление с GROUP BY и HAVING: статистика по аэропортам
CREATE VIEW airport_statistics_view AS
SELECT 
    a.airport_id,
    a.airport_name,
    COUNT(p.personal_id) as employee_count,
    COUNT(ac.aircraft_id) as aircraft_count,
    AVG(p.salary) as avg_salary,
    SUM(p.salary) as total_salary_budget
FROM Airports a
LEFT JOIN Personal p ON a.airport_id = p.airport_id AND p.is_active = TRUE
LEFT JOIN Aircrafts ac ON a.airport_id = ac.airport_id
WHERE a.is_active = TRUE
GROUP BY a.airport_id, a.airport_name
HAVING COUNT(p.personal_id) > 0
ORDER BY employee_count DESC;

-- 4. Представление: маршруты с информацией об аэропортах
CREATE VIEW route_details_view AS
SELECT 
    r.route_id,
    r.route_code,
    start_ap.airport_name as start_airport,
    end_ap.airport_name as end_airport,
    ac.aircraft_name,
    r.time_start,
    r.time_end,
    r.flight_time,
    r.base_price
FROM Routes r
JOIN Airports start_ap ON r.airport_id_start = start_ap.airport_id
JOIN Airports end_ap ON r.airport_id_end = end_ap.airport_id
JOIN Aircrafts ac ON r.aircraft_id = ac.aircraft_id
WHERE r.status = 'scheduled';

-- ТРИГГЕРЫ

-- 1. Триггер для автоматического обновления даты последнего обслуживания
CREATE OR REPLACE FUNCTION update_last_maintenance()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status = 'maintenance' AND OLD.status != 'maintenance' THEN
        NEW.last_maintenance = CURRENT_DATE;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_update_maintenance
    BEFORE UPDATE ON Aircrafts
    FOR EACH ROW
    EXECUTE FUNCTION update_last_maintenance();

-- 2. Триггер для проверки доступности самолета при создании маршрута
CREATE OR REPLACE FUNCTION check_aircraft_availability()
RETURNS TRIGGER AS $$
BEGIN
    -- Проверяем, не занят ли самолет в это время другими маршрутами
    IF EXISTS (
        SELECT 1 FROM Routes 
        WHERE aircraft_id = NEW.aircraft_id 
        AND route_id != NEW.route_id
        AND status = 'scheduled'
        AND (
            (NEW.time_start BETWEEN time_start AND time_end) OR
            (NEW.time_end BETWEEN time_start AND time_end) OR
            (time_start BETWEEN NEW.time_start AND NEW.time_end)
        )
    ) THEN
        RAISE EXCEPTION 'Самолет уже занят в указанное время';
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_check_aircraft_availability
    BEFORE INSERT OR UPDATE ON Routes
    FOR EACH ROW
    EXECUTE FUNCTION check_aircraft_availability();

-- 3. Триггер для каскадного обновления статуса сотрудников при деактивации экипажа
CREATE OR REPLACE FUNCTION update_personal_on_crew_deactivate()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.is_active = FALSE AND OLD.is_active = TRUE THEN
        UPDATE Personal 
        SET crew_id = NULL 
        WHERE crew_id = NEW.crew_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_update_personal_on_crew_deactivate
    BEFORE UPDATE ON Crews
    FOR EACH ROW
    EXECUTE FUNCTION update_personal_on_crew_deactivate();

-- 4. Триггер для ведения истории изменений зарплат (денормализация)
CREATE TABLE salary_history (
    history_id SERIAL PRIMARY KEY,
    personal_id INTEGER NOT NULL,
    old_salary DECIMAL(10,2),
    new_salary DECIMAL(10,2),
    change_date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    changed_by TEXT DEFAULT CURRENT_USER
);

CREATE OR REPLACE FUNCTION log_salary_changes()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.salary IS DISTINCT FROM NEW.salary THEN
        INSERT INTO salary_history (personal_id, old_salary, new_salary)
        VALUES (NEW.personal_id, OLD.salary, NEW.salary);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_log_salary_changes
    AFTER UPDATE ON Personal
    FOR EACH ROW
    EXECUTE FUNCTION log_salary_changes();

-- 5. Триггер для автоматического создания кода маршрута
CREATE OR REPLACE FUNCTION generate_route_code()
RETURNS TRIGGER AS $$
DECLARE
    start_code VARCHAR(3);
    end_code VARCHAR(3);
BEGIN
    SELECT airport_code INTO start_code FROM Airports WHERE airport_id = NEW.airport_id_start;
    SELECT airport_code INTO end_code FROM Airports WHERE airport_id = NEW.airport_id_end;
    
    NEW.route_code := start_code || '-' || end_code || '-' || TO_CHAR(NEW.time_start, 'YYYYMMDD');
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trigger_generate_route_code
    BEFORE INSERT ON Routes
    FOR EACH ROW
    EXECUTE FUNCTION generate_route_code();
