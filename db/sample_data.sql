-- =====================================================================
-- Sample data for development and testing.
-- Run AFTER schema.sql:   psql -d warehouse -f db/seed.sql
-- Safe to re-run: it clears the tables first.
--
-- All test users have the password:  password123
-- (stored as a bcrypt hash, the way the real login will check it)
-- =====================================================================

TRUNCATE demand_history, purchase_order_lines, purchase_orders, stock_transfers,
         sales_order_lines, sales_orders, inventory, users, supplier_products,
         suppliers, products, warehouses RESTART IDENTITY CASCADE;

-- ---------- Warehouses ----------
INSERT INTO warehouses (warehouse_id, name, city) VALUES
('WH-A', 'Karachi Central', 'Karachi'),
('WH-B', 'Lahore North',    'Lahore'),
('WH-C', 'Islamabad East',  'Islamabad');

-- ---------- Products ----------
INSERT INTO products (sku_id, name, category, unit_cost) VALUES
('SKU-101', 'Rubber rain boots',      'Footwear',    1800),
('SKU-102', 'Running shoes',          'Footwear',    4500),
('SKU-201', 'Wireless mouse',         'Electronics', 1200),
('SKU-202', 'USB-C charger 65W',      'Electronics', 3200),
('SKU-203', '24-inch monitor',        'Electronics', 32000),
('SKU-301', 'Cooking oil 5L',         'Grocery',     2600),
('SKU-302', 'Basmati rice 10kg',      'Grocery',     3900),
('SKU-303', 'Tea 950g',               'Grocery',     1650),
('SKU-401', 'Office chair',           'Furniture',   14500),
('SKU-402', 'Steel shelf rack',       'Furniture',   9800);

-- ---------- Suppliers ----------
-- actual_lead_days and on_time_rate are filled in later by the supplier score
INSERT INTO suppliers (supplier_id, name, contract_lead_days, actual_lead_days, on_time_rate) VALUES
('SUP-01', 'Indus Footwear Co.',      5,  6.5, 0.800),
('SUP-02', 'TechLink Distributors',   7,  7.0, 0.950),
('SUP-03', 'Punjab Foods Wholesale',  3,  4.5, 0.700),
('SUP-04', 'Comfort Furniture Ltd.', 10, 14.0, 0.550);

INSERT INTO supplier_products (supplier_id, sku_id, unit_price, min_order_qty) VALUES
('SUP-01', 'SKU-101', 1750, 20),
('SUP-01', 'SKU-102', 4400, 10),
('SUP-02', 'SKU-201', 1150, 25),
('SUP-02', 'SKU-202', 3100, 20),
('SUP-02', 'SKU-203', 31000, 5),
('SUP-03', 'SKU-301', 2500, 30),
('SUP-03', 'SKU-302', 3800, 30),
('SUP-03', 'SKU-303', 1600, 40),
('SUP-04', 'SKU-401', 14000, 5),
('SUP-04', 'SKU-402', 9500, 5);

-- ---------- Users (password for all: password123) ----------
INSERT INTO users (name, email, password_hash, role, warehouse_id) VALUES
('Admin User',     'admin@warehouse.test',    '$2b$10$ndP.oCpNg3qKLSWlcVhujebFurKqBnxnEMLSNj87ke3wKj9.N7KL6', 'admin',   NULL),
('Maria Manager',  'manager@warehouse.test',  '$2b$10$ndP.oCpNg3qKLSWlcVhujebFurKqBnxnEMLSNj87ke3wKj9.N7KL6', 'manager', NULL),
('Ali Clerk',      'clerk.a@warehouse.test',  '$2b$10$ndP.oCpNg3qKLSWlcVhujebFurKqBnxnEMLSNj87ke3wKj9.N7KL6', 'clerk',   'WH-A'),
('Sara Clerk',     'clerk.b@warehouse.test',  '$2b$10$ndP.oCpNg3qKLSWlcVhujebFurKqBnxnEMLSNj87ke3wKj9.N7KL6', 'clerk',   'WH-B'),
('Usman Clerk',    'clerk.c@warehouse.test',  '$2b$10$ndP.oCpNg3qKLSWlcVhujebFurKqBnxnEMLSNj87ke3wKj9.N7KL6', 'clerk',   'WH-C');

-- ---------- Inventory: every product in every warehouse ----------
-- A few rows are deliberately low or nearly out, so the dashboard and
-- reorder engine have something to show.
INSERT INTO inventory (warehouse_id, sku_id, on_hand_qty, reserved_qty, reorder_point, safety_stock)
SELECT w.warehouse_id, p.sku_id, 120, 0, 40, 15
FROM warehouses w CROSS JOIN products p;

UPDATE inventory SET on_hand_qty = 1                    WHERE warehouse_id = 'WH-A' AND sku_id = 'SKU-101'; -- last unit: race test
UPDATE inventory SET on_hand_qty = 25                   WHERE warehouse_id = 'WH-A' AND sku_id = 'SKU-301'; -- below reorder point
UPDATE inventory SET on_hand_qty = 30, reserved_qty = 8 WHERE warehouse_id = 'WH-B' AND sku_id = 'SKU-202'; -- low
UPDATE inventory SET on_hand_qty = 0                    WHERE warehouse_id = 'WH-C' AND sku_id = 'SKU-203'; -- out of stock
UPDATE inventory SET on_hand_qty = 300                  WHERE sku_id = 'SKU-402';                           -- overstocked, slow seller

-- ---------- Sales history: last 90 days ----------
-- Grocery sells fast, furniture and monitors sell slowly, with random noise
-- and an occasional spike.
INSERT INTO demand_history (warehouse_id, sku_id, sale_date, qty_sold)
SELECT w.warehouse_id,
       p.sku_id,
       d::date,
       GREATEST(0, ROUND(
           CASE p.category
               WHEN 'Grocery'     THEN 9
               WHEN 'Footwear'    THEN 4
               WHEN 'Electronics' THEN CASE WHEN p.sku_id = 'SKU-203' THEN 1 ELSE 5 END
               ELSE 0.5
           END
           * (0.6 + random() * 0.8)                                 -- daily noise
           * CASE WHEN random() < 0.05 THEN 2.5 ELSE 1 END          -- rare spike
       ))::int
FROM warehouses w
CROSS JOIN products p
CROSS JOIN generate_series(CURRENT_DATE - 90, CURRENT_DATE - 1, interval '1 day') AS d;

-- ---------- A few past purchase orders (for supplier scores) ----------
INSERT INTO purchase_orders (warehouse_id, supplier_id, status, ordered_at, expected_at, received_at) VALUES
('WH-A', 'SUP-03', 'received',  now() - interval '40 days', now() - interval '37 days', now() - interval '35 days'),
('WH-B', 'SUP-02', 'received',  now() - interval '30 days', now() - interval '23 days', now() - interval '23 days'),
('WH-C', 'SUP-04', 'received',  now() - interval '25 days', now() - interval '15 days', now() - interval '10 days'),
('WH-A', 'SUP-01', 'approved',  now() - interval '2 days',  now() + interval '3 days',  NULL),
('WH-B', 'SUP-03', 'suggested', NULL,                       NULL,                       NULL);

INSERT INTO purchase_order_lines (warehouse_id, po_id, sku_id, qty_ordered, qty_received, unit_price) VALUES
('WH-A', 1, 'SKU-301', 100, 100, 2500),
('WH-B', 2, 'SKU-202',  40,  40, 3100),
('WH-C', 3, 'SKU-401',  10,  10, 14000),
('WH-A', 4, 'SKU-101',  50,   0, 1750),
('WH-B', 5, 'SKU-302',  60,   0, 3800);
