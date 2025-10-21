-- Minimal seed data for parking system
-- Creates one tenant, one lot with levels and spots, a customer with vehicle, simple rate

INSERT INTO tenants (name) VALUES ('Acme Parking') ON CONFLICT (name) DO NOTHING;

WITH t AS (
  SELECT id AS tenant_id FROM tenants WHERE name = 'Acme Parking'
)
INSERT INTO lots (tenant_id, name, address_line1, city, region, postal_code, country, timezone)
SELECT tenant_id, 'Downtown Garage', '123 Main St', 'Metropolis', 'CA', '94000', 'US', 'America/Los_Angeles'
FROM t
ON CONFLICT DO NOTHING;

WITH l AS (
  SELECT id AS lot_id FROM lots WHERE name = 'Downtown Garage'
)
INSERT INTO levels (lot_id, name, ordinal)
SELECT lot_id, 'L1', 1 FROM l
ON CONFLICT DO NOTHING;

WITH l AS (
  SELECT id AS lot_id FROM lots WHERE name = 'Downtown Garage'
),
lev AS (
  SELECT id AS level_id FROM levels WHERE name = 'L1'
)
INSERT INTO spots (lot_id, level_id, code, type, is_ev_charger, is_accessible)
SELECT l.lot_id, lev.level_id, s.code, s.type::spot_type, s.is_ev, s.is_acc
FROM (
  VALUES
   ('A-01','compact',false,false),
   ('A-02','regular',false,false),
   ('A-03','regular',false,true),
   ('EV-01','ev',true,false)
) AS s(code, type, is_ev, is_acc), l, lev
ON CONFLICT DO NOTHING;

-- customer and vehicle
WITH t AS (
  SELECT id AS tenant_id FROM tenants WHERE name = 'Acme Parking'
)
INSERT INTO customers (tenant_id, full_name, email, phone_e164)
SELECT tenant_id, 'Jane Doe', 'jane@example.com', '+14155550100' FROM t
ON CONFLICT DO NOTHING;

WITH t AS (
  SELECT id AS tenant_id FROM tenants WHERE name = 'Acme Parking'
), c AS (
  SELECT id AS customer_id FROM customers WHERE email = 'jane@example.com'
)
INSERT INTO vehicles (tenant_id, customer_id, plate_number, state_region, type, color, make, model, ev_capable)
SELECT t.tenant_id, c.customer_id, '7ABC123', 'CA', 'car', 'Blue', 'Toyota', 'Camry', false
FROM t, c
ON CONFLICT DO NOTHING;

-- rate
WITH l AS (
  SELECT id AS lot_id FROM lots WHERE name = 'Downtown Garage'
)
INSERT INTO rates (lot_id, name, currency, base_cents, hourly_cents, daily_max_cents, weekday_mask, is_active)
SELECT lot_id, 'Standard', 'USD', 200, 300, 2500, 127, true FROM l
ON CONFLICT DO NOTHING;
