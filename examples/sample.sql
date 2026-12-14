PRAGMA foreign_keys = ON;

CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE,
  age INTEGER,
  created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE products (
  id INTEGER PRIMARY KEY,
  sku TEXT NOT NULL UNIQUE,
  title TEXT NOT NULL,
  price REAL NOT NULL DEFAULT 0,
  stock INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE orders (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  product_id INTEGER NOT NULL REFERENCES products(id),
  quantity INTEGER NOT NULL DEFAULT 1,
  ordered_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT
) WITHOUT ROWID;

CREATE INDEX idx_users_name ON users(name);
CREATE INDEX idx_orders_user ON orders(user_id);

CREATE VIEW adult_users AS
  SELECT id, name, email FROM users WHERE age >= 18;

CREATE VIEW order_summary AS
  SELECT o.id, u.name AS customer, p.title AS product, o.quantity, p.price
  FROM orders o
  JOIN users u ON u.id = o.user_id
  JOIN products p ON p.id = o.product_id;

CREATE TRIGGER trg_users_touch AFTER UPDATE ON users
BEGIN
  UPDATE users SET created_at = CURRENT_TIMESTAMP WHERE id = NEW.id;
END;

INSERT INTO users (name, email, age) VALUES
  ('Ann Lee', 'ann@example.com', 31),
  ('Bob Stone', 'bob@example.com', 27),
  ('Carla Diaz', 'carla@example.com', 41),
  ('Derek Fox', 'derek@example.com', 19),
  ('Eva Nunez', 'eva@example.com', 52),
  ('Farid Khan', 'farid@example.com', 23),
  ('Grace Ho', 'grace@example.com', 36),
  ('Hugo Martin', 'hugo@example.com', 28),
  ('Iris Young', 'iris@example.com', 17),
  ('Jonas Berg', 'jonas@example.com', 44);

INSERT INTO products (sku, title, price, stock) VALUES
  ('KEY-001', 'Mechanical Keyboard', 89.00, 24),
  ('MOU-002', 'Wireless Mouse', 39.50, 80),
  ('MON-003', '27-inch Monitor', 329.00, 12),
  ('CAB-004', 'USB-C Cable', 12.99, 200),
  ('SSD-005', '1 TB SSD', 119.00, 35);

INSERT INTO orders (user_id, product_id, quantity) VALUES
  (1, 1, 1), (1, 4, 2), (2, 2, 1), (3, 3, 1),
  (3, 5, 2), (4, 4, 3), (5, 1, 1), (6, 2, 1),
  (7, 3, 2), (8, 5, 1), (10, 4, 4);

INSERT INTO settings (key, value) VALUES
  ('theme', 'light'),
  ('page_size', '200');

-- A table with enough rows to exercise paging in the UI.
CREATE TABLE events (
  id INTEGER PRIMARY KEY,
  kind TEXT NOT NULL,
  payload TEXT,
  at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);

WITH RECURSIVE n(i) AS (
  SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 240
)
INSERT INTO events (kind, payload)
SELECT
  CASE i % 3 WHEN 0 THEN 'open' WHEN 1 THEN 'click' ELSE 'close' END,
  'event payload ' || i
FROM n;
