-- ============ object-relational feature 1: composite type ============
CREATE TYPE addr_type AS (street text, city text, postal text, country char(2));

CREATE TABLE category (
  category_id serial PRIMARY KEY,
  name        text NOT NULL UNIQUE,
  parent_id   int REFERENCES category(category_id)
);

CREATE TABLE customer (
  customer_id serial PRIMARY KEY,
  email       text NOT NULL UNIQUE CHECK (email ~* '^[^@]+@[^@]+\.[^@]+$'),
  full_name   text NOT NULL,
  address     addr_type,
  phone       text CHECK (phone ~ '^\+?[0-9]{7,15}$'),
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE product (
  product_id  serial PRIMARY KEY,
  sku         text NOT NULL UNIQUE,
  name        text NOT NULL,
  price       numeric(12,2) NOT NULL CHECK (price > 0),
  category_id int NOT NULL REFERENCES category(category_id),
  tags        text[] NOT NULL DEFAULT '{}',      -- OR feature 2: array
  specs       jsonb  NOT NULL DEFAULT '{}',
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE inventory (
  product_id int PRIMARY KEY REFERENCES product(product_id),
  qty        int NOT NULL CHECK (qty >= 0),       -- hard guard against oversell
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE shop_order (
  order_id    serial PRIMARY KEY,
  customer_id int NOT NULL REFERENCES customer(customer_id),
  status      text NOT NULL DEFAULT 'pending'
              CHECK (status IN ('pending','placed','paid','shipped','cancelled','refunded')),
  total       numeric(12,2) NOT NULL DEFAULT 0 CHECK (total >= 0),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE order_item (
  order_id   int NOT NULL REFERENCES shop_order(order_id) ON DELETE CASCADE,
  product_id int NOT NULL REFERENCES product(product_id),
  qty        int NOT NULL CHECK (qty > 0),
  unit_price numeric(12,2) NOT NULL CHECK (unit_price > 0),
  PRIMARY KEY (order_id, product_id)
);

-- Payment details are normalized into subtype tables. PostgreSQL table
-- inheritance does not enforce primary-key uniqueness across child tables.
CREATE TABLE payment (
  payment_id serial PRIMARY KEY,
  order_id   int NOT NULL REFERENCES shop_order(order_id),
  amount     numeric(12,2) NOT NULL CHECK (amount > 0),
  method     text NOT NULL CHECK (method IN ('card','wallet','cod')),
  status     text NOT NULL DEFAULT 'pending'
             CHECK (status IN ('pending','captured','refunded')),
  paid_at    timestamptz
);
CREATE TABLE card_payment (
  payment_id int PRIMARY KEY REFERENCES payment(payment_id) ON DELETE CASCADE,
  card_last4 char(4) NOT NULL CHECK (card_last4 ~ '^[0-9]{4}$'),
  expiry     date,
  auth_code  text
);
CREATE TABLE wallet_payment (
  payment_id     int PRIMARY KEY REFERENCES payment(payment_id) ON DELETE CASCADE,
  provider       text NOT NULL,
  wallet_txn_ref text NOT NULL UNIQUE
);

CREATE TABLE review (
  review_id   serial PRIMARY KEY,
  customer_id int NOT NULL REFERENCES customer(customer_id),
  product_id  int NOT NULL REFERENCES product(product_id),
  rating      int NOT NULL CHECK (rating BETWEEN 1 AND 5),
  body        text,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (customer_id, product_id)
);

CREATE TABLE audit_log (
  audit_id   bigserial PRIMARY KEY,
  table_name text NOT NULL,
  op         text NOT NULL,
  row_pk     int,
  payload    jsonb,
  at         timestamptz NOT NULL DEFAULT now()
);