-- ============================================================
-- Проект: Управление пунктом выдачи заказов (ПВЗ)
-- PostgreSQL 18
--
-- Полный сценарий для НОВОЙ, ПУСТОЙ базы данных.
-- Не запускайте этот файл поверх уже заполненной базы pvz_management:
-- таблицы и тестовые данные уже существуют, повторный запуск приведёт
-- к ошибкам дублирования.
--
-- Для повторного развёртывания создайте отдельную пустую БД и запустите
-- этот файл в Query Tool pgAdmin.
-- ============================================================

BEGIN;

-- 1. Таблицы

CREATE TABLE pickup_point (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code VARCHAR(20) NOT NULL UNIQUE,
    name VARCHAR(120) NOT NULL,
    address VARCHAR(250) NOT NULL,
    city VARCHAR(100) NOT NULL,
    phone VARCHAR(20),
    opening_time TIME NOT NULL,
    closing_time TIME NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    CHECK (closing_time > opening_time)
);

CREATE TABLE employee (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pickup_point_id BIGINT NOT NULL REFERENCES pickup_point(id),
    employee_no VARCHAR(20) NOT NULL UNIQUE,
    last_name VARCHAR(80) NOT NULL,
    first_name VARCHAR(80) NOT NULL,
    middle_name VARCHAR(80),
    job_title VARCHAR(20) NOT NULL
        CHECK (job_title IN ('оператор', 'администратор')),
    phone VARCHAR(20),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE customer (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    last_name VARCHAR(80) NOT NULL,
    first_name VARCHAR(80) NOT NULL,
    middle_name VARCHAR(80),
    phone VARCHAR(20) NOT NULL,
    email VARCHAR(254) UNIQUE,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE product (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku VARCHAR(40) NOT NULL UNIQUE,
    name VARCHAR(200) NOT NULL,
    category VARCHAR(100),
    current_price NUMERIC(12,2) NOT NULL CHECK (current_price >= 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE customer_order (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_number VARCHAR(40) NOT NULL UNIQUE,
    customer_id BIGINT NOT NULL REFERENCES customer(id),
    pickup_point_id BIGINT NOT NULL REFERENCES pickup_point(id),
    pickup_code VARCHAR(20) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    storage_until TIMESTAMPTZ NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'создан',
    payment_status VARCHAR(20) NOT NULL DEFAULT 'ожидает',
    CHECK (storage_until >= created_at),
    CHECK (status IN (
        'создан', 'в_пути', 'принят_в_ПВЗ',
        'готов_к_выдаче', 'выдан', 'отменён',
        'возврат_отправителю'
    )),
    CHECK (payment_status IN ('ожидает', 'оплачен', 'возвращён'))
);

CREATE TABLE order_item (
    order_id BIGINT NOT NULL REFERENCES customer_order(id),
    product_id BIGINT NOT NULL REFERENCES product(id),
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(12,2) NOT NULL CHECK (unit_price >= 0),
    PRIMARY KEY (order_id, product_id)
);

CREATE TABLE inbound_delivery (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    delivery_number VARCHAR(50) NOT NULL,
    pickup_point_id BIGINT NOT NULL REFERENCES pickup_point(id),
    carrier VARCHAR(100) NOT NULL,
    arrived_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    accepted_by_employee_id BIGINT REFERENCES employee(id),
    status VARCHAR(20) NOT NULL DEFAULT 'ожидает',
    UNIQUE (pickup_point_id, delivery_number),
    CHECK (status IN ('ожидает', 'принята', 'закрыта'))
);

CREATE TABLE storage_cell (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pickup_point_id BIGINT NOT NULL REFERENCES pickup_point(id),
    code VARCHAR(30) NOT NULL,
    storage_zone VARCHAR(50) NOT NULL,
    rack_no INTEGER NOT NULL CHECK (rack_no > 0),
    shelf_no INTEGER NOT NULL CHECK (shelf_no > 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (pickup_point_id, code)
);

CREATE TABLE parcel (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    barcode VARCHAR(60) NOT NULL UNIQUE,
    order_id BIGINT NOT NULL REFERENCES customer_order(id),
    inbound_delivery_id BIGINT NOT NULL REFERENCES inbound_delivery(id),
    storage_cell_id BIGINT REFERENCES storage_cell(id),
    weight_kg NUMERIC(8,3) NOT NULL CHECK (weight_kg > 0),
    accepted_at TIMESTAMPTZ,
    status VARCHAR(32) NOT NULL DEFAULT 'в_пути',
    CHECK (status IN (
        'в_пути', 'принята', 'на_хранении',
        'выдана', 'возврат_отправителю'
    )),
    CHECK (
        status <> 'на_хранении'
        OR (storage_cell_id IS NOT NULL AND accepted_at IS NOT NULL)
    ),
    CHECK (
        status NOT IN ('принята', 'на_хранении', 'выдана')
        OR accepted_at IS NOT NULL
    )
);

CREATE TABLE order_status_history (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL REFERENCES customer_order(id),
    old_status VARCHAR(32) NOT NULL,
    new_status VARCHAR(32) NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    changed_by_employee_id BIGINT REFERENCES employee(id),
    comment TEXT,
    CHECK (old_status <> new_status)
);

-- 2. Индексы

CREATE INDEX idx_employee_point_active
ON employee (pickup_point_id, is_active);

CREATE INDEX idx_storage_cell_point_active
ON storage_cell (pickup_point_id, is_active);

CREATE INDEX idx_order_point_status_until
ON customer_order (pickup_point_id, status, storage_until);

CREATE INDEX idx_order_customer_created
ON customer_order (customer_id, created_at DESC);

CREATE INDEX idx_order_item_product
ON order_item (product_id);

CREATE INDEX idx_delivery_point_arrived
ON inbound_delivery (pickup_point_id, arrived_at DESC);

CREATE INDEX idx_delivery_employee
ON inbound_delivery (accepted_by_employee_id);

CREATE INDEX idx_parcel_order_status
ON parcel (order_id, status);

CREATE INDEX idx_parcel_delivery
ON parcel (inbound_delivery_id);

CREATE INDEX idx_parcel_storage_cell_fk
ON parcel (storage_cell_id);

CREATE UNIQUE INDEX uq_parcel_occupied_cell
ON parcel (storage_cell_id)
WHERE storage_cell_id IS NOT NULL
AND status = 'на_хранении';

CREATE INDEX idx_history_order_changed
ON order_status_history (order_id, changed_at DESC);

CREATE INDEX idx_history_changed_at
ON order_status_history (changed_at);

-- 3. Функция и триггер истории статусов заказов

CREATE OR REPLACE FUNCTION log_order_status_change()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO order_status_history (
            order_id,
            old_status,
            new_status,
            changed_at
        )
        VALUES (
            NEW.id,
            OLD.status,
            NEW.status,
            CURRENT_TIMESTAMP
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_order_status_history
AFTER UPDATE OF status ON customer_order
FOR EACH ROW
EXECUTE FUNCTION log_order_status_change();

-- 4. Представления

CREATE OR REPLACE VIEW v_order_details AS
SELECT
    o.id AS order_id,
    o.order_number,
    o.pickup_code,
    o.created_at,
    o.storage_until,
    o.status,
    o.payment_status,
    c.last_name || ' ' || c.first_name AS customer_name,
    c.phone AS customer_phone,
    p.name AS pickup_point_name,
    p.address AS pickup_point_address
FROM customer_order o
JOIN customer c ON c.id = o.customer_id
JOIN pickup_point p ON p.id = o.pickup_point_id;

CREATE OR REPLACE VIEW v_parcel_tracking AS
SELECT
    pa.id AS parcel_id,
    pa.barcode,
    o.order_number,
    pa.weight_kg,
    pa.status AS parcel_status,
    pa.accepted_at,
    sc.code AS storage_cell,
    d.delivery_number
FROM parcel pa
JOIN customer_order o ON o.id = pa.order_id
JOIN inbound_delivery d ON d.id = pa.inbound_delivery_id
LEFT JOIN storage_cell sc ON sc.id = pa.storage_cell_id;

-- 5. Тестовые данные

INSERT INTO pickup_point
(code, name, address, city, phone, opening_time, closing_time)
VALUES
('PVZ-001', 'ПВЗ Центральный', 'ул. Ленина, 10', 'Москва', '+74950000001', '09:00', '21:00'),
('PVZ-002', 'ПВЗ Северный', 'ул. Северная, 25', 'Москва', '+74950000002', '10:00', '20:00');

INSERT INTO employee
(pickup_point_id, employee_no, last_name, first_name, middle_name, job_title, phone)
VALUES
(1, 'EMP-001', 'Иванов', 'Алексей', 'Петрович', 'администратор', '+79000000001'),
(1, 'EMP-002', 'Петрова', 'Мария', 'Ивановна', 'оператор', '+79000000002'),
(2, 'EMP-003', 'Сидоров', 'Дмитрий', 'Олегович', 'оператор', '+79000000003');

INSERT INTO customer
(last_name, first_name, middle_name, phone, email)
VALUES
('Смирнов', 'Иван', 'Андреевич', '+79110000001', 'ivan@example.com'),
('Кузнецова', 'Анна', 'Сергеевна', '+79110000002', 'anna@example.com'),
('Попов', 'Максим', NULL, '+79110000003', 'maxim@example.com'),
('Васильева', 'Елена', 'Павловна', '+79110000004', 'elena@example.com'),
('Морозов', 'Павел', NULL, '+79110000005', 'pavel@example.com');

INSERT INTO product
(sku, name, category, current_price)
VALUES
('PR-001', 'Смартфон', 'Электроника', 25000.00),
('PR-002', 'Наушники', 'Электроника', 3500.00),
('PR-003', 'Футболка', 'Одежда', 1200.00),
('PR-004', 'Книга', 'Книги', 800.00),
('PR-005', 'Рюкзак', 'Аксессуары', 2800.00),
('PR-006', 'Кружка', 'Посуда', 450.00),
('PR-007', 'Клавиатура', 'Электроника', 2200.00),
('PR-008', 'Настольная лампа', 'Дом', 1600.00);

INSERT INTO customer_order
(order_number, customer_id, pickup_point_id, pickup_code, storage_until, status, payment_status)
VALUES
('ORD-001', 1, 1, 'CODE-001', CURRENT_TIMESTAMP + INTERVAL '5 days', 'готов_к_выдаче', 'оплачен'),
('ORD-002', 2, 1, 'CODE-002', CURRENT_TIMESTAMP + INTERVAL '4 days', 'принят_в_ПВЗ', 'оплачен'),
('ORD-003', 3, 2, 'CODE-003', CURRENT_TIMESTAMP + INTERVAL '3 days', 'в_пути', 'ожидает'),
('ORD-004', 4, 2, 'CODE-004', CURRENT_TIMESTAMP + INTERVAL '6 days', 'создан', 'ожидает'),
('ORD-005', 5, 1, 'CODE-005', CURRENT_TIMESTAMP + INTERVAL '2 days', 'готов_к_выдаче', 'оплачен');

INSERT INTO order_item
(order_id, product_id, quantity, unit_price)
VALUES
(1, 1, 1, 25000.00),
(1, 2, 1, 3500.00),
(2, 3, 2, 1200.00),
(3, 4, 1, 800.00),
(4, 5, 1, 2800.00),
(5, 6, 2, 450.00),
(5, 7, 1, 2200.00);

INSERT INTO inbound_delivery
(delivery_number, pickup_point_id, carrier, accepted_by_employee_id, status)
VALUES
('DEL-001', 1, 'Служба доставки А', 1, 'принята'),
('DEL-002', 1, 'Служба доставки Б', 2, 'принята'),
('DEL-003', 2, 'Служба доставки А', 3, 'принята');

INSERT INTO storage_cell
(pickup_point_id, code, storage_zone, rack_no, shelf_no)
VALUES
(1, 'A-01', 'Основная', 1, 1),
(1, 'A-02', 'Основная', 1, 2),
(1, 'A-03', 'Основная', 1, 3),
(2, 'B-01', 'Основная', 1, 1),
(2, 'B-02', 'Основная', 1, 2);

INSERT INTO parcel
(barcode, order_id, inbound_delivery_id, storage_cell_id, weight_kg, accepted_at, status)
VALUES
('BAR-001', 1, 1, 1, 1.250, CURRENT_TIMESTAMP, 'на_хранении'),
('BAR-002', 2, 2, NULL, 2.100, CURRENT_TIMESTAMP, 'принята'),
('BAR-003', 3, 3, NULL, 0.850, NULL, 'в_пути'),
('BAR-004', 4, 3, NULL, 1.500, NULL, 'в_пути'),
('BAR-005', 5, 1, 2, 3.200, CURRENT_TIMESTAMP, 'на_хранении');

INSERT INTO order_status_history
(order_id, old_status, new_status, comment)
VALUES
(1, 'создан', 'готов_к_выдаче', 'Заказ подготовлен к выдаче'),
(2, 'создан', 'принят_в_ПВЗ', 'Посылка принята в пункте выдачи'),
(3, 'создан', 'в_пути', 'Заказ передан в доставку'),
(5, 'создан', 'готов_к_выдаче', 'Заказ подготовлен к выдаче');

-- 6. Демонстрация работы триггера:
-- изменение статуса заказа 4 автоматически добавляет запись в историю.

UPDATE customer_order
SET status = 'в_пути'
WHERE id = 4;

-- 7. Проверки ограничений.
-- Каждый тест ожидает ошибку ограничения и перехватывает её.
-- Если ограничение не сработает, тест завершится ошибкой.

DO $$
BEGIN
    INSERT INTO order_item
    (order_id, product_id, quantity, unit_price)
    VALUES (4, 8, 0, 100.00);

    RAISE EXCEPTION 'Ошибка: некорректное количество было принято';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE 'Проверка пройдена: количество 0 запрещено';
END;
$$;

DO $$
BEGIN
    INSERT INTO parcel
    (barcode, order_id, inbound_delivery_id, weight_kg)
    VALUES ('BAR-001', 4, 3, 1.000);

    RAISE EXCEPTION 'Ошибка: повторный штрихкод принят';
EXCEPTION
    WHEN unique_violation THEN
        RAISE NOTICE 'Проверка пройдена: повторный штрихкод запрещён';
END;
$$;

DO $$
BEGIN
    INSERT INTO customer_order
    (order_number, customer_id, pickup_point_id, pickup_code, storage_until)
    VALUES (
        'TEST-FK-001',
        99999,
        1,
        'TEST-CODE-001',
        CURRENT_TIMESTAMP + INTERVAL '5 days'
    );

    RAISE EXCEPTION 'Ошибка: заказ с несуществующим клиентом принят';
EXCEPTION
    WHEN foreign_key_violation THEN
        RAISE NOTICE 'Проверка пройдена: несуществующий клиент запрещён';
END;
$$;

DO $$
BEGIN
    INSERT INTO parcel
    (barcode, order_id, inbound_delivery_id, storage_cell_id, weight_kg, accepted_at, status)
    VALUES
    ('TEST-CELL-001', 4, 3, 1, 1.000, CURRENT_TIMESTAMP, 'на_хранении');

    RAISE EXCEPTION 'Ошибка: занятая ячейка использована повторно';
EXCEPTION
    WHEN unique_violation THEN
        RAISE NOTICE 'Проверка пройдена: занятая ячейка не может использоваться повторно';
END;
$$;

COMMIT;
