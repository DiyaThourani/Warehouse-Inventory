-- =====================================================================
-- Warehouse Inventory and Supplier Coordination System
-- PostgreSQL schema (12 tables)
--
-- Run this on ONE normal PostgreSQL database first (week 2).
-- citus_setup.sql turns it into a distributed database later (week 3).
--
-- Rule used everywhere: tables that grow with warehouse activity carry
-- warehouse_id and have it FIRST in their primary key, so each
-- warehouse's rows can live together on that warehouse's node.
-- =====================================================================

-- ---------- Status types (enums) ----------
CREATE TYPE user_role       AS ENUM ('clerk', 'manager', 'admin');
CREATE TYPE order_status    AS ENUM ('pending', 'confirmed', 'cancelled');
CREATE TYPE po_status       AS ENUM ('suggested', 'approved', 'received', 'cancelled');
CREATE TYPE transfer_status AS ENUM ('in_transit', 'received', 'cancelled');


-- =====================================================================
-- REFERENCE TABLES (small, read often; copied to every node)
-- Owner: Person 3 (except where noted)
-- =====================================================================

CREATE TABLE warehouses (
    warehouse_id  TEXT PRIMARY KEY,              -- e.g. 'WH-A'
    name          TEXT NOT NULL,
    city          TEXT NOT NULL
);

CREATE TABLE products (
    sku_id        TEXT PRIMARY KEY,              -- e.g. 'SKU-101'
    name          TEXT NOT NULL,
    category      TEXT NOT NULL,
    unit_cost     NUMERIC(10,2) NOT NULL CHECK (unit_cost >= 0)
    -- extra details (size, storage needs...) live in MongoDB: product_specs
);

CREATE TABLE suppliers (
    supplier_id         TEXT PRIMARY KEY,        -- e.g. 'SUP-01'
    name                TEXT NOT NULL,
    contract_lead_days  INT  NOT NULL CHECK (contract_lead_days > 0),  -- what they promise
    actual_lead_days    NUMERIC(5,1),            -- 90-day average, updated on each delivery
    on_time_rate        NUMERIC(4,3) CHECK (on_time_rate BETWEEN 0 AND 1)
    -- full contract (price tiers, penalties...) lives in MongoDB: supplier_contracts
);

CREATE TABLE supplier_products (
    supplier_id    TEXT NOT NULL REFERENCES suppliers(supplier_id),
    sku_id         TEXT NOT NULL REFERENCES products(sku_id),
    unit_price     NUMERIC(10,2) NOT NULL CHECK (unit_price >= 0),
    min_order_qty  INT NOT NULL DEFAULT 1 CHECK (min_order_qty > 0),
    PRIMARY KEY (supplier_id, sku_id)
);

CREATE TABLE users (
    user_id        SERIAL PRIMARY KEY,
    name           TEXT NOT NULL,
    email          TEXT NOT NULL UNIQUE,
    password_hash  TEXT NOT NULL,                -- never store plain passwords
    role           user_role NOT NULL,
    warehouse_id   TEXT REFERENCES warehouses(warehouse_id)  -- NULL for admin / manager of all
);


-- =====================================================================
-- DISTRIBUTED TABLES (grow with each warehouse; split by warehouse_id)
-- =====================================================================

-- ---------- Person 1: stock and orders ----------

CREATE TABLE inventory (
    warehouse_id   TEXT NOT NULL REFERENCES warehouses(warehouse_id),
    sku_id         TEXT NOT NULL REFERENCES products(sku_id),
    on_hand_qty    INT  NOT NULL DEFAULT 0,      -- physically on the shelf
    reserved_qty   INT  NOT NULL DEFAULT 0,      -- promised to open orders
    reorder_point  INT  NOT NULL DEFAULT 0,      -- set by the reorder engine
    safety_stock   INT  NOT NULL DEFAULT 0,      -- set by the reorder engine
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (warehouse_id, sku_id),
    CHECK (on_hand_qty >= 0),
    CHECK (reserved_qty >= 0),
    CHECK (reserved_qty <= on_hand_qty)          -- can never promise more than we have
);
-- available quantity = on_hand_qty - reserved_qty (calculated, not stored)

CREATE TABLE sales_orders (
    warehouse_id   TEXT NOT NULL REFERENCES warehouses(warehouse_id),
    order_id       BIGSERIAL,
    created_by     INT REFERENCES users(user_id),
    status         order_status NOT NULL DEFAULT 'pending',
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (warehouse_id, order_id)
);

CREATE TABLE sales_order_lines (
    warehouse_id   TEXT   NOT NULL,
    order_id       BIGINT NOT NULL,
    sku_id         TEXT   NOT NULL REFERENCES products(sku_id),
    qty            INT    NOT NULL CHECK (qty > 0),
    PRIMARY KEY (warehouse_id, order_id, sku_id),
    FOREIGN KEY (warehouse_id, order_id) REFERENCES sales_orders(warehouse_id, order_id)
);

CREATE TABLE stock_transfers (
    from_wh        TEXT NOT NULL REFERENCES warehouses(warehouse_id),
    transfer_id    BIGSERIAL,
    to_wh          TEXT NOT NULL REFERENCES warehouses(warehouse_id),
    sku_id         TEXT NOT NULL REFERENCES products(sku_id),
    qty            INT  NOT NULL CHECK (qty > 0),
    status         transfer_status NOT NULL DEFAULT 'in_transit',
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at   TIMESTAMPTZ,
    PRIMARY KEY (from_wh, transfer_id),
    CHECK (from_wh <> to_wh)
);

-- ---------- Person 2: buying and reordering ----------

CREATE TABLE purchase_orders (
    warehouse_id   TEXT NOT NULL REFERENCES warehouses(warehouse_id),
    po_id          BIGSERIAL,
    supplier_id    TEXT NOT NULL REFERENCES suppliers(supplier_id),
    status         po_status NOT NULL DEFAULT 'suggested',
    approved_by    INT REFERENCES users(user_id),
    ordered_at     TIMESTAMPTZ,                  -- set when approved
    expected_at    TIMESTAMPTZ,                  -- ordered_at + supplier lead time
    received_at    TIMESTAMPTZ,                  -- set when goods arrive
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (warehouse_id, po_id)
);

CREATE TABLE purchase_order_lines (
    warehouse_id   TEXT   NOT NULL,
    po_id          BIGINT NOT NULL,
    sku_id         TEXT   NOT NULL REFERENCES products(sku_id),
    qty_ordered    INT    NOT NULL CHECK (qty_ordered > 0),
    qty_received   INT    NOT NULL DEFAULT 0 CHECK (qty_received >= 0),
    unit_price     NUMERIC(10,2) NOT NULL CHECK (unit_price >= 0),
    PRIMARY KEY (warehouse_id, po_id, sku_id),
    FOREIGN KEY (warehouse_id, po_id) REFERENCES purchase_orders(warehouse_id, po_id)
);

-- Sales history, split into one partition per month.
-- The partition column (sale_date) must be part of the primary key.
CREATE TABLE demand_history (
    warehouse_id   TEXT NOT NULL,
    sku_id         TEXT NOT NULL,
    sale_date      DATE NOT NULL,
    qty_sold       INT  NOT NULL CHECK (qty_sold >= 0),
    PRIMARY KEY (warehouse_id, sku_id, sale_date)
) PARTITION BY RANGE (sale_date);

-- 90 days of sample data + the coming months
CREATE TABLE demand_history_2026_09 PARTITION OF demand_history FOR VALUES FROM ('2026-09-01') TO ('2026-10-01');
CREATE TABLE demand_history_2026_10 PARTITION OF demand_history FOR VALUES FROM ('2026-10-01') TO ('2026-11-01');
CREATE TABLE demand_history_2026_11 PARTITION OF demand_history FOR VALUES FROM ('2026-11-01') TO ('2026-12-01');
CREATE TABLE demand_history_2026_12 PARTITION OF demand_history FOR VALUES FROM ('2026-12-01') TO ('2027-01-01');
CREATE TABLE demand_history_2027_01 PARTITION OF demand_history FOR VALUES FROM ('2027-01-01') TO ('2027-02-01');
CREATE TABLE demand_history_2027_02 PARTITION OF demand_history FOR VALUES FROM ('2027-02-01') TO ('2027-03-01');


-- =====================================================================
-- INDEXES (Person 2 measures these with EXPLAIN ANALYZE)
-- =====================================================================
CREATE INDEX idx_po_status           ON purchase_orders (warehouse_id, status);
CREATE INDEX idx_po_supplier         ON purchase_orders (supplier_id, received_at);
CREATE INDEX idx_orders_created      ON sales_orders (warehouse_id, created_at);
CREATE INDEX idx_transfers_status    ON stock_transfers (from_wh, status);


-- =====================================================================
-- HANDY VIEW: available stock and risk, used by the dashboard
-- =====================================================================
CREATE VIEW stock_status AS
SELECT  i.warehouse_id,
        i.sku_id,
        p.name AS product_name,
        i.on_hand_qty,
        i.reserved_qty,
        i.on_hand_qty - i.reserved_qty AS available_qty,
        i.reorder_point,
        CASE
            WHEN i.on_hand_qty - i.reserved_qty = 0             THEN 'out'
            WHEN i.on_hand_qty - i.reserved_qty <= i.reorder_point THEN 'low'
            ELSE 'ok'
        END AS risk
FROM inventory i
JOIN products  p ON p.sku_id = i.sku_id;
