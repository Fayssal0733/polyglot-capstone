-- ============ categories ============
INSERT INTO category (category_id, name, parent_id) VALUES
  (1, 'Electronics', NULL),
  (2, 'Audio',       1),
  (3, 'Headphones',  2),
  (4, 'Apparel',     NULL),
  (5, 'Books',       NULL);
SELECT setval('category_category_id_seq', 5);

-- ============ customers ============
INSERT INTO customer (customer_id, email, full_name, address, phone) VALUES
  (1, 'alice@shop.test', 'Alice Martin',
    ROW('1 Main St','Algiers','16000','DZ')::addr_type, '+213555111111'),
  (2, 'bob@shop.test',   'Bob Chen',
    ROW('2 Side St','Oran','31000','DZ')::addr_type, '+213555222222'),
  (3, 'carol@shop.test', 'Carol Diallo',
    ROW('3 Road','Constantine','25000','DZ')::addr_type, '+213555333333');
SELECT setval('customer_customer_id_seq', 3);

-- ============ products ============
INSERT INTO product (product_id, sku, name, price, category_id, tags, specs) VALUES
  (1, 'SKU-HP-001','BT Headphones A',  89.99, 3, ARRAY['sale','audio'],   '{"color":"black","bluetooth":"5.3"}'),
  (2, 'SKU-HP-002','BT Headphones B', 149.00, 3, ARRAY['new','audio'],    '{"color":"white","bluetooth":"5.2"}'),
  (3, 'SKU-TS-001','Cotton T-Shirt',   19.99, 4, ARRAY['sale','apparel'], '{"size":"M","color":"blue"}'),
  (4, 'SKU-BK-001','SQL for Smarties', 54.00, 5, ARRAY['new','books'],    '{"lang":"en","pages":800}'),
  (5, 'SKU-PH-001','USB-C Phone',     399.00, 1, ARRAY['new','mobile'],   '{"color":"black","storage_gb":128}');
SELECT setval('product_product_id_seq', 5);

-- ============ inventory ============
INSERT INTO inventory (product_id, qty) VALUES
  (1, 50), (2, 30), (3, 200), (4, 20), (5, 10);

-- ============ reference orders ============
INSERT INTO shop_order (order_id, customer_id, status) VALUES
  (1, 1, 'placed'),
  (2, 2, 'placed'),
  (3, 1, 'shipped');
SELECT setval('shop_order_order_id_seq', 3);

INSERT INTO order_item (order_id, product_id, qty, unit_price) VALUES
  (1, 1, 1,  89.99),
  (1, 4, 2,  54.00),
  (2, 3, 3,  19.99),
  (3, 5, 1, 399.00),
  (3, 2, 1, 149.00);

-- ============ one card + one wallet payment ============
INSERT INTO payment (payment_id, order_id, amount, method, status, paid_at) VALUES
  (1, 1, 197.99, 'card', 'captured', now()),
  (2, 2,  59.97, 'wallet', 'captured', now());

INSERT INTO card_payment (payment_id, card_last4, expiry, auth_code)
VALUES (1, '4242', '2027-06-30', 'AUTH123');

INSERT INTO wallet_payment (payment_id, provider, wallet_txn_ref)
VALUES (2, 'PayPal', 'WAL-456');

SELECT setval('payment_payment_id_seq', 2);

-- ============ reviews ============
INSERT INTO review (review_id, customer_id, product_id, rating, body) VALUES
  (1, 1, 1, 5, 'Great sound, comfortable'),
  (2, 2, 1, 4, 'Good value'),
  (3, 3, 3, 3, 'Fit is fine'),
  (4, 1, 5, 5, 'Best phone ever'),
  (5, 2, 4, 5, 'Excellent reference');
SELECT setval('review_review_id_seq', 5);

-- ============ refresh materialized view ============
REFRESH MATERIALIZED VIEW mv_product_sales;