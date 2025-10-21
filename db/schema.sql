-- PostgreSQL schema for a parking system
-- Entities: lots, levels, spots, vehicles, customers, permits, sessions, rates, payments
-- Includes constraints, indices, and helpful enums

-- Idempotence: drop types and tables if needed (safe for fresh setups)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_type WHERE typname = 'spot_type') THEN
    DROP TYPE spot_type;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_type WHERE typname = 'vehicle_type') THEN
    DROP TYPE vehicle_type;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_status') THEN
    DROP TYPE payment_status;
  END IF;
EXCEPTION WHEN insufficient_privilege THEN
  -- Ignore if we don't have rights to drop types
  NULL;
END $$;

CREATE TYPE spot_type AS ENUM ('compact', 'regular', 'large', 'motorcycle', 'ev');
CREATE TYPE vehicle_type AS ENUM ('car', 'motorcycle', 'truck', 'van', 'ev');
CREATE TYPE payment_status AS ENUM ('pending', 'authorized', 'captured', 'refunded', 'failed', 'voided');

CREATE TABLE IF NOT EXISTS tenants (
  id            BIGSERIAL PRIMARY KEY,
  name          TEXT NOT NULL UNIQUE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS lots (
  id            BIGSERIAL PRIMARY KEY,
  tenant_id     BIGINT NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  name          TEXT NOT NULL,
  address_line1 TEXT,
  address_line2 TEXT,
  city          TEXT,
  region        TEXT,
  postal_code   TEXT,
  country       TEXT,
  timezone      TEXT NOT NULL DEFAULT 'UTC',
  is_active     BOOLEAN NOT NULL DEFAULT TRUE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, name)
);

CREATE TABLE IF NOT EXISTS levels (
  id            BIGSERIAL PRIMARY KEY,
  lot_id        BIGINT NOT NULL REFERENCES lots(id) ON DELETE CASCADE,
  name          TEXT NOT NULL,
  ordinal       INT NOT NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (lot_id, name),
  UNIQUE (lot_id, ordinal)
);

CREATE TABLE IF NOT EXISTS spots (
  id            BIGSERIAL PRIMARY KEY,
  lot_id        BIGINT NOT NULL REFERENCES lots(id) ON DELETE CASCADE,
  level_id      BIGINT REFERENCES levels(id) ON DELETE SET NULL,
  code          TEXT NOT NULL,
  type          spot_type NOT NULL DEFAULT 'regular',
  is_ev_charger BOOLEAN NOT NULL DEFAULT FALSE,
  is_accessible BOOLEAN NOT NULL DEFAULT FALSE,
  is_reserved   BOOLEAN NOT NULL DEFAULT FALSE,
  is_active     BOOLEAN NOT NULL DEFAULT TRUE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (lot_id, code)
);

CREATE TABLE IF NOT EXISTS customers (
  id            BIGSERIAL PRIMARY KEY,
  tenant_id     BIGINT NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  full_name     TEXT NOT NULL,
  email         TEXT,
  phone_e164    TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, email),
  UNIQUE (tenant_id, phone_e164)
);

CREATE TABLE IF NOT EXISTS vehicles (
  id            BIGSERIAL PRIMARY KEY,
  tenant_id     BIGINT NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  customer_id   BIGINT REFERENCES customers(id) ON DELETE SET NULL,
  plate_number  TEXT NOT NULL,
  state_region  TEXT,
  type          vehicle_type NOT NULL DEFAULT 'car',
  color         TEXT,
  make          TEXT,
  model         TEXT,
  ev_capable    BOOLEAN NOT NULL DEFAULT FALSE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, plate_number)
);

CREATE TABLE IF NOT EXISTS permits (
  id            BIGSERIAL PRIMARY KEY,
  tenant_id     BIGINT NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  vehicle_id    BIGINT NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
  lot_id        BIGINT REFERENCES lots(id) ON DELETE SET NULL,
  reserved_spot BIGINT REFERENCES spots(id) ON DELETE SET NULL,
  label         TEXT NOT NULL,
  valid_from    TIMESTAMPTZ NOT NULL,
  valid_to      TIMESTAMPTZ,
  is_active     BOOLEAN NOT NULL DEFAULT TRUE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (valid_to IS NULL OR valid_to > valid_from),
  UNIQUE (tenant_id, vehicle_id, label)
);

CREATE TABLE IF NOT EXISTS rates (
  id            BIGSERIAL PRIMARY KEY,
  lot_id        BIGINT NOT NULL REFERENCES lots(id) ON DELETE CASCADE,
  name          TEXT NOT NULL,
  currency      TEXT NOT NULL DEFAULT 'USD',
  -- pricing model: simple base + hourly increment, optional daily/max
  base_cents    INT NOT NULL DEFAULT 0,
  hourly_cents  INT NOT NULL DEFAULT 0,
  daily_max_cents INT,
  overnight_flat_cents INT,
  applies_from  TIME,
  applies_to    TIME,
  weekday_mask  INT NOT NULL DEFAULT 127, -- bitmask Sun..Sat (1..64), 127=all days
  is_active     BOOLEAN NOT NULL DEFAULT TRUE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (lot_id, name)
);

CREATE TABLE IF NOT EXISTS sessions (
  id            BIGSERIAL PRIMARY KEY,
  tenant_id     BIGINT NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  lot_id        BIGINT NOT NULL REFERENCES lots(id) ON DELETE CASCADE,
  spot_id       BIGINT REFERENCES spots(id) ON DELETE SET NULL,
  vehicle_id    BIGINT NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
  permit_id     BIGINT REFERENCES permits(id) ON DELETE SET NULL,
  rate_id       BIGINT REFERENCES rates(id) ON DELETE SET NULL,
  started_at    TIMESTAMPTZ NOT NULL,
  ended_at      TIMESTAMPTZ,
  duration_sec  INT GENERATED ALWAYS AS (CASE WHEN ended_at IS NULL THEN NULL ELSE GREATEST(0, EXTRACT(EPOCH FROM (ended_at - started_at))::INT) END) STORED,
  gross_cents   INT,
  discount_cents INT DEFAULT 0,
  net_cents     INT,
  currency      TEXT NOT NULL DEFAULT 'USD',
  status        TEXT NOT NULL DEFAULT 'open', -- open, closed, void
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ended_at IS NULL OR ended_at > started_at)
);

CREATE TABLE IF NOT EXISTS payments (
  id            BIGSERIAL PRIMARY KEY,
  session_id    BIGINT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  provider      TEXT NOT NULL, -- e.g. stripe, cash, kiosk
  provider_ref  TEXT,
  amount_cents  INT NOT NULL,
  currency      TEXT NOT NULL DEFAULT 'USD',
  status        payment_status NOT NULL DEFAULT 'pending',
  paid_at       TIMESTAMPTZ,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- simple audit timestamps
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END; $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_lots_updated BEFORE UPDATE ON lots FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_levels_updated BEFORE UPDATE ON levels FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_spots_updated BEFORE UPDATE ON spots FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_customers_updated BEFORE UPDATE ON customers FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_vehicles_updated BEFORE UPDATE ON vehicles FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_permits_updated BEFORE UPDATE ON permits FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_rates_updated BEFORE UPDATE ON rates FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_sessions_updated BEFORE UPDATE ON sessions FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER trg_payments_updated BEFORE UPDATE ON payments FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Helpful indices
CREATE INDEX IF NOT EXISTS idx_lots_tenant ON lots(tenant_id);
CREATE INDEX IF NOT EXISTS idx_levels_lot ON levels(lot_id);
CREATE INDEX IF NOT EXISTS idx_spots_lot_code ON spots(lot_id, code);
CREATE INDEX IF NOT EXISTS idx_spots_level ON spots(level_id);
CREATE INDEX IF NOT EXISTS idx_customers_tenant_email ON customers(tenant_id, email);
CREATE INDEX IF NOT EXISTS idx_vehicles_tenant_plate ON vehicles(tenant_id, plate_number);
CREATE INDEX IF NOT EXISTS idx_permits_vehicle ON permits(vehicle_id);
CREATE INDEX IF NOT EXISTS idx_rates_lot ON rates(lot_id);
CREATE INDEX IF NOT EXISTS idx_sessions_vehicle_time ON sessions(vehicle_id, started_at);
CREATE INDEX IF NOT EXISTS idx_sessions_lot_status ON sessions(lot_id, status);
CREATE INDEX IF NOT EXISTS idx_payments_session_status ON payments(session_id, status);
