-- ============================================================================
-- PLATAFORMA BANCARIA DIGITAL (USD) - BASE DE DATOS POSTGRESQL COMPLETA
-- ============================================================================

BEGIN;

SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET TIME ZONE 'UTC';
SET client_min_messages TO WARNING;

-- ============================================================================
-- 0. LIMPIEZA IDEMPOTENTE (Permite re-ejecutar el script sin conflictos)
-- ============================================================================
DROP VIEW IF EXISTS v_ledger_audit_check CASCADE;
DROP VIEW IF EXISTS v_account_monthly_cashflow CASCADE;
DROP VIEW IF EXISTS v_customer_360 CASCADE;

DROP FUNCTION IF EXISTS fn_execute_transaction(
    UUID, UUID, UUID, UUID,
     TEXT, TEXT, NUMERIC, NUMERIC,
    VARCHAR, VARCHAR, TEXT, TIMESTAMPTZ
) CASCADE;
DROP FUNCTION IF EXISTS fn_touch_updated_at() CASCADE;

DROP TABLE IF EXISTS notifications CASCADE;
DROP TABLE IF EXISTS ledger_entries CASCADE;
DROP TABLE IF EXISTS transactions CASCADE;
DROP TABLE IF EXISTS beneficiaries CASCADE;
DROP TABLE IF EXISTS cards CASCADE;
DROP TABLE IF EXISTS accounts CASCADE;
DROP TABLE IF EXISTS user_sessions CASCADE;
DROP TABLE IF EXISTS kyc_profiles CASCADE;
DROP TABLE IF EXISTS users CASCADE;

DROP TYPE IF EXISTS notification_category_enum CASCADE;
DROP TYPE IF EXISTS notification_channel_enum CASCADE;
DROP TYPE IF EXISTS ledger_entry_type_enum CASCADE;
DROP TYPE IF EXISTS tx_status_enum CASCADE;
DROP TYPE IF EXISTS tx_category_enum CASCADE;
DROP TYPE IF EXISTS tx_type_enum CASCADE;
DROP TYPE IF EXISTS card_status_enum CASCADE;
DROP TYPE IF EXISTS card_network_enum CASCADE;
DROP TYPE IF EXISTS card_type_enum CASCADE;
DROP TYPE IF EXISTS account_status_enum CASCADE;
DROP TYPE IF EXISTS account_type_enum CASCADE;
DROP TYPE IF EXISTS device_type_enum CASCADE;
DROP TYPE IF EXISTS kyc_status_enum CASCADE;
DROP TYPE IF EXISTS risk_level_enum CASCADE;
DROP TYPE IF EXISTS document_type_enum CASCADE;
DROP TYPE IF EXISTS user_status_enum CASCADE;

-- ============================================================================
-- 1. EXTENSIONES Y TIPOS ENUM
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

CREATE TYPE user_status_enum AS ENUM ('active', 'suspended', 'closed');
CREATE TYPE document_type_enum AS ENUM ('ssn', 'passport', 'driver_license', 'national_id');
CREATE TYPE risk_level_enum AS ENUM ('low', 'medium', 'high');
CREATE TYPE kyc_status_enum AS ENUM ('pending', 'verified', 'rejected');
CREATE TYPE device_type_enum AS ENUM ('ios', 'android', 'web');

CREATE TYPE account_type_enum AS ENUM ('checking', 'savings');
CREATE TYPE account_status_enum AS ENUM ('active', 'frozen', 'closed');

CREATE TYPE card_type_enum AS ENUM ('debit', 'credit');
CREATE TYPE card_network_enum AS ENUM ('visa', 'mastercard');
CREATE TYPE card_status_enum AS ENUM ('active', 'frozen', 'expired', 'cancelled');

CREATE TYPE tx_type_enum AS ENUM (
    'deposit',
    'withdrawal',
    'p2p_transfer',
    'wire_transfer',
    'card_purchase',
    'fee',
    'refund'
);

CREATE TYPE tx_category_enum AS ENUM (
    'payroll',
    'groceries',
    'dining',
    'travel',
    'utilities',
    'subscriptions',
    'shopping',
    'transfer',
    'atm',
    'fee',
    'refund'
);

CREATE TYPE tx_status_enum AS ENUM ('pending', 'completed', 'failed', 'reversed');
CREATE TYPE ledger_entry_type_enum AS ENUM ('debit', 'credit');

CREATE TYPE notification_channel_enum AS ENUM ('push', 'email', 'sms');
CREATE TYPE notification_category_enum AS ENUM ('transaction', 'security', 'kyc', 'account');

-- ============================================================================
-- 2. TABLAS DEL ESQUEMA (9 TABLAS PRINCIPALES EN USD)
-- ============================================================================

-- 2.1 Usuarios
CREATE TABLE users (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           VARCHAR(255) NOT NULL UNIQUE,
    phone           VARCHAR(30) NOT NULL UNIQUE,
    password_hash   TEXT NOT NULL,
    first_name      VARCHAR(100) NOT NULL,
    last_name       VARCHAR(100) NOT NULL,
    status          user_status_enum NOT NULL DEFAULT 'active',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_users_email_format CHECK (POSITION('@' IN email) > 1)
);

-- 2.2 Perfiles KYC (Know Your Customer)
CREATE TABLE kyc_profiles (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
    document_type       document_type_enum NOT NULL,
    document_number     VARCHAR(50) NOT NULL,
    date_of_birth       DATE NOT NULL,
    country_code        CHAR(2) NOT NULL DEFAULT 'US',
    address_line        VARCHAR(255) NOT NULL,
    city                VARCHAR(100) NOT NULL,
    state               VARCHAR(100) NOT NULL,
    postal_code         VARCHAR(20) NOT NULL,
    occupation          VARCHAR(120) NOT NULL,
    annual_income_usd   NUMERIC(18, 2) NOT NULL CHECK (annual_income_usd >= 0),
    risk_level          risk_level_enum NOT NULL DEFAULT 'low',
    kyc_status          kyc_status_enum NOT NULL DEFAULT 'pending',
    verified_at         TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_kyc_document UNIQUE (document_type, document_number, country_code),
    CONSTRAINT chk_kyc_verified_ts CHECK (
        (kyc_status = 'verified' AND verified_at IS NOT NULL)
        OR (kyc_status <> 'verified')
    )
);

-- 2.3 Sesiones de Usuario y Auditoría de Acceso
CREATE TABLE user_sessions (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    ip_address      INET NOT NULL,
    user_agent      TEXT NOT NULL,
    device_type     device_type_enum NOT NULL,
    location_city   VARCHAR(100),
    is_successful   BOOLEAN NOT NULL DEFAULT TRUE,
    failure_reason  VARCHAR(150),
    login_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    logout_at       TIMESTAMPTZ,
    CONSTRAINT chk_session_logout CHECK (logout_at IS NULL OR logout_at >= login_at)
);

-- 2.4 Cuentas Bancarias (Exclusivamente en USD)
CREATE TABLE accounts (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    account_number      CHAR(12) NOT NULL UNIQUE,
    routing_number      CHAR(9) NOT NULL DEFAULT '021000021',
    account_type        account_type_enum NOT NULL,
    alias               VARCHAR(100) NOT NULL,
    currency            CHAR(3) NOT NULL DEFAULT 'USD',
    balance             NUMERIC(18, 2) NOT NULL DEFAULT 0.00,
    available_balance   NUMERIC(18, 2) NOT NULL DEFAULT 0.00,
    overdraft_limit     NUMERIC(18, 2) NOT NULL DEFAULT 0.00,
    status              account_status_enum NOT NULL DEFAULT 'active',
    opened_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    closed_at           TIMESTAMPTZ,
    CONSTRAINT chk_accounts_currency_usd CHECK (currency = 'USD'),
    CONSTRAINT chk_accounts_overdraft_nonneg CHECK (overdraft_limit >= 0),
    CONSTRAINT chk_accounts_solvency CHECK (balance + overdraft_limit >= 0),
    CONSTRAINT chk_accounts_available_le_balance CHECK (available_balance <= balance),
    CONSTRAINT chk_accounts_available_solvency CHECK (available_balance + overdraft_limit >= 0)
);

-- 2.5 Tarjetas de Débito y Crédito (USD)
CREATE TABLE cards (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id              UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    card_type               card_type_enum NOT NULL,
    network                 card_network_enum NOT NULL,
    masked_pan              VARCHAR(19) NOT NULL UNIQUE,
    last4                   CHAR(4) NOT NULL,
    cardholder_name         VARCHAR(150) NOT NULL,
    exp_month               SMALLINT NOT NULL CHECK (exp_month BETWEEN 1 AND 12),
    exp_year                SMALLINT NOT NULL CHECK (exp_year BETWEEN 2023 AND 2040),
    credit_limit_usd        NUMERIC(18, 2),
    daily_limit_usd         NUMERIC(18, 2) NOT NULL DEFAULT 2500.00 CHECK (daily_limit_usd > 0),
    is_contactless          BOOLEAN NOT NULL DEFAULT TRUE,
    international_enabled   BOOLEAN NOT NULL DEFAULT TRUE,
    status                  card_status_enum NOT NULL DEFAULT 'active',
    issued_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_cards_credit_limit CHECK (
        (card_type = 'debit' AND credit_limit_usd IS NULL)
        OR (card_type = 'credit' AND credit_limit_usd IS NOT NULL AND credit_limit_usd > 0)
    )
);

-- 2.6 Beneficiarios / Contactos Agendados
CREATE TABLE beneficiaries (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    alias               VARCHAR(100) NOT NULL,
    recipient_name      VARCHAR(150) NOT NULL,
    bank_name           VARCHAR(120) NOT NULL,
    routing_number      CHAR(9) NOT NULL,
    account_number      VARCHAR(20) NOT NULL,
    linked_account_id   UUID REFERENCES accounts(id) ON DELETE SET NULL,
    currency            CHAR(3) NOT NULL DEFAULT 'USD',
    is_favorite         BOOLEAN NOT NULL DEFAULT FALSE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_beneficiaries_currency_usd CHECK (currency = 'USD'),
    CONSTRAINT uq_user_beneficiary_account UNIQUE (user_id, routing_number, account_number)
);

-- 2.7 Transacciones Financieras (USD)
CREATE TABLE transactions (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reference_code          VARCHAR(32) NOT NULL UNIQUE,
    source_account_id       UUID REFERENCES accounts(id) ON DELETE RESTRICT,
    destination_account_id  UUID REFERENCES accounts(id) ON DELETE RESTRICT,
    beneficiary_id          UUID REFERENCES beneficiaries(id) ON DELETE SET NULL,
    card_id                 UUID REFERENCES cards(id) ON DELETE SET NULL,
    tx_type                 tx_type_enum NOT NULL,
    category                tx_category_enum NOT NULL,
    currency                CHAR(3) NOT NULL DEFAULT 'USD',
    amount_usd              NUMERIC(18, 2) NOT NULL CHECK (amount_usd > 0),
    fee_usd                 NUMERIC(18, 2) NOT NULL DEFAULT 0.00 CHECK (fee_usd >= 0),
    merchant_name           VARCHAR(150),
    description             VARCHAR(255) NOT NULL,
    status                  tx_status_enum NOT NULL DEFAULT 'completed',
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    processed_at            TIMESTAMPTZ,
    CONSTRAINT chk_tx_currency_usd CHECK (currency = 'USD'),
    CONSTRAINT chk_tx_has_account CHECK (
        source_account_id IS NOT NULL OR destination_account_id IS NOT NULL
    ),
    CONSTRAINT chk_tx_distinct_accounts CHECK (
        source_account_id IS DISTINCT FROM destination_account_id
    )
);

-- 2.8 Libro Contable Inmutable (Ledger Entries)
CREATE TABLE ledger_entries (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entry_seq           BIGSERIAL NOT NULL UNIQUE,
    transaction_id      UUID NOT NULL REFERENCES transactions(id) ON DELETE RESTRICT,
    account_id          UUID NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
    entry_type          ledger_entry_type_enum NOT NULL,
    currency            CHAR(3) NOT NULL DEFAULT 'USD',
    amount_usd          NUMERIC(18, 2) NOT NULL CHECK (amount_usd > 0),
    balance_before_usd  NUMERIC(18, 2) NOT NULL,
    balance_after_usd   NUMERIC(18, 2) NOT NULL,
    description         VARCHAR(255) NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_ledger_currency_usd CHECK (currency = 'USD'),
    CONSTRAINT chk_ledger_math_integrity CHECK (
        (entry_type = 'credit' AND balance_after_usd = balance_before_usd + amount_usd)
        OR (entry_type = 'debit' AND balance_after_usd = balance_before_usd - amount_usd)
    )
);

-- 2.9 Notificaciones al Usuario
CREATE TABLE notifications (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    transaction_id  UUID REFERENCES transactions(id) ON DELETE SET NULL,
    channel         notification_channel_enum NOT NULL,
    category        notification_category_enum NOT NULL,
    title           VARCHAR(160) NOT NULL,
    message         TEXT NOT NULL,
    is_read         BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 3. ÍNDICES Y TRIGGERS
-- ============================================================================
CREATE INDEX idx_users_status ON users(status);
CREATE INDEX idx_kyc_status_risk ON kyc_profiles(kyc_status, risk_level);
CREATE INDEX idx_sessions_user_login ON user_sessions(user_id, login_at DESC);

CREATE INDEX idx_accounts_user_id ON accounts(user_id);
CREATE INDEX idx_accounts_status_type ON accounts(status, account_type);

CREATE INDEX idx_cards_account_id ON cards(account_id);
CREATE INDEX idx_cards_status ON cards(status);

CREATE INDEX idx_beneficiaries_user_id ON beneficiaries(user_id);
CREATE INDEX idx_beneficiaries_linked_acct ON beneficiaries(linked_account_id) WHERE linked_account_id IS NOT NULL;

CREATE INDEX idx_tx_source_created ON transactions(source_account_id, created_at DESC) WHERE source_account_id IS NOT NULL;
CREATE INDEX idx_tx_dest_created ON transactions(destination_account_id, created_at DESC) WHERE destination_account_id IS NOT NULL;
CREATE INDEX idx_tx_status_type ON transactions(status, tx_type);
CREATE INDEX idx_tx_card_id ON transactions(card_id) WHERE card_id IS NOT NULL;
CREATE INDEX idx_tx_created_at ON transactions(created_at DESC);

CREATE INDEX idx_ledger_account_seq ON ledger_entries(account_id, entry_seq DESC);
CREATE INDEX idx_ledger_transaction_id ON ledger_entries(transaction_id);
CREATE INDEX idx_ledger_created_at ON ledger_entries(created_at DESC);

CREATE INDEX idx_notifications_user_unread ON notifications(user_id, is_read, created_at DESC);

-- Trigger para mantener updated_at al día en users
CREATE OR REPLACE FUNCTION fn_touch_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql AS $fn_touch$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$fn_touch$;

CREATE TRIGGER trg_users_updated_at
BEFORE UPDATE ON users
FOR EACH ROW
EXECUTE FUNCTION fn_touch_updated_at();

-- ============================================================================
-- 4. FUNCIÓN MOTOR TRANSACCIONAL Y CONTABLE (fn_execute_transaction)
-- ============================================================================
CREATE OR REPLACE FUNCTION fn_execute_transaction(
    p_source_account_id      UUID,
    p_destination_account_id UUID,
    p_beneficiary_id         UUID,
    p_card_id                UUID,
    p_tx_type                TEXT,
    p_category               TEXT,
    p_amount_usd             NUMERIC(18, 2),
    p_fee_usd                NUMERIC(18, 2),
    p_merchant_name          VARCHAR(150),
    p_description            VARCHAR(255),
    p_status                 TEXT DEFAULT 'completed',
    p_created_at             TIMESTAMPTZ DEFAULT NOW()
)
RETURNS UUID
LANGUAGE plpgsql AS $fn_exec$
DECLARE
    v_tx_id             UUID;
    v_ref_code          VARCHAR(32);
    v_src_balance       NUMERIC(18, 2);
    v_src_avail         NUMERIC(18, 2);
    v_src_overdraft     NUMERIC(18, 2);
    v_dst_balance       NUMERIC(18, 2);
    v_total_debit       NUMERIC(18, 2);
BEGIN
    v_total_debit := p_amount_usd + COALESCE(p_fee_usd, 0.00);

    -- Bloqueo determinista por orden de UUID para evitar deadlocks en concurrencia
    IF p_source_account_id IS NOT NULL AND p_destination_account_id IS NOT NULL THEN
        PERFORM 1
        FROM accounts
        WHERE id IN (p_source_account_id, p_destination_account_id)
        ORDER BY id
        FOR UPDATE;
    ELSIF p_source_account_id IS NOT NULL THEN
        PERFORM 1 FROM accounts WHERE id = p_source_account_id FOR UPDATE;
    ELSIF p_destination_account_id IS NOT NULL THEN
        PERFORM 1 FROM accounts WHERE id = p_destination_account_id FOR UPDATE;
    ELSE
        RAISE EXCEPTION 'Una transacción requiere cuenta origen o cuenta destino';
    END IF;

    -- Generar código único de referencia bancaria
    v_ref_code := 'TXN-' || TO_CHAR(p_created_at, 'YYYYMMDD') || '-' ||
                  UPPER(SUBSTR(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 10));

    -- Validar fondos en cuenta origen para estados que comprometen saldo
    IF p_source_account_id IS NOT NULL AND p_status IN ('completed', 'pending', 'reversed') THEN
        SELECT balance, available_balance, overdraft_limit
        INTO v_src_balance, v_src_avail, v_src_overdraft
        FROM accounts
        WHERE id = p_source_account_id;

        IF (v_src_avail - v_total_debit + v_src_overdraft) < 0 THEN
            RAISE EXCEPTION 'Fondos insuficientes en cuenta % (disponible: %, requerido: %)',
                p_source_account_id, v_src_avail, v_total_debit;
        END IF;
    END IF;

    -- Insertar registro maestro en transactions
    INSERT INTO transactions (
        reference_code,
        source_account_id,
        destination_account_id,
        beneficiary_id,
        card_id,
        tx_type,
        category,
        currency,
        amount_usd,
        fee_usd,
        merchant_name,
        description,
        status,
        created_at,
        processed_at
    ) VALUES (
        v_ref_code,
        p_source_account_id,
        p_destination_account_id,
        p_beneficiary_id,
        p_card_id,
        p_tx_type::tx_type_enum,
        p_category::tx_category_enum,
        'USD',
        p_amount_usd,
        COALESCE(p_fee_usd, 0.00),
        p_merchant_name,
        p_description,
        p_status::tx_status_enum,
        p_created_at,
        CASE WHEN p_status = 'pending' THEN NULL ELSE p_created_at END
    )
    RETURNING id INTO v_tx_id;

    -- Caso 1: COMPLETED -> impacta saldos reales y libro contable
    IF p_status = 'completed' THEN
        IF p_source_account_id IS NOT NULL THEN
            INSERT INTO ledger_entries (
                transaction_id, account_id, entry_type, currency,
                amount_usd, balance_before_usd, balance_after_usd, description, created_at
            ) VALUES (
                v_tx_id, p_source_account_id, 'debit', 'USD',
                p_amount_usd, v_src_balance, v_src_balance - p_amount_usd, p_description, p_created_at
            );
            v_src_balance := v_src_balance - p_amount_usd;

            IF COALESCE(p_fee_usd, 0.00) > 0 THEN
                INSERT INTO ledger_entries (
                    transaction_id, account_id, entry_type, currency,
                    amount_usd, balance_before_usd, balance_after_usd, description, created_at
                ) VALUES (
                    v_tx_id, p_source_account_id, 'debit', 'USD',
                    p_fee_usd, v_src_balance, v_src_balance - p_fee_usd,
                    'Fee asociada: ' || p_description, p_created_at
                );
                v_src_balance := v_src_balance - p_fee_usd;
            END IF;

            UPDATE accounts
            SET balance = v_src_balance,
                available_balance = available_balance - v_total_debit
            WHERE id = p_source_account_id;
        END IF;

        IF p_destination_account_id IS NOT NULL THEN
            SELECT balance INTO v_dst_balance
            FROM accounts
            WHERE id = p_destination_account_id;

            INSERT INTO ledger_entries (
                transaction_id, account_id, entry_type, currency,
                amount_usd, balance_before_usd, balance_after_usd, description, created_at
            ) VALUES (
                v_tx_id, p_destination_account_id, 'credit', 'USD',
                p_amount_usd, v_dst_balance, v_dst_balance + p_amount_usd, p_description, p_created_at
            );

            UPDATE accounts
            SET balance = v_dst_balance + p_amount_usd,
                available_balance = available_balance + p_amount_usd
            WHERE id = p_destination_account_id;
        END IF;

    -- Caso 2: PENDING -> retiene saldo disponible en origen sin asentar aún en ledger
    ELSIF p_status = 'pending' THEN
        IF p_source_account_id IS NOT NULL THEN
            UPDATE accounts
            SET available_balance = available_balance - v_total_debit
            WHERE id = p_source_account_id;
        END IF;

    -- Caso 3: REVERSED -> asienta el débito original y el contra-asiento (crédito de reverso)
    ELSIF p_status = 'reversed' THEN
        IF p_source_account_id IS NOT NULL THEN
            INSERT INTO ledger_entries (
                transaction_id, account_id, entry_type, currency,
                amount_usd, balance_before_usd, balance_after_usd, description, created_at
            ) VALUES (
                v_tx_id, p_source_account_id, 'debit', 'USD',
                p_amount_usd, v_src_balance, v_src_balance - p_amount_usd, p_description, p_created_at
            );

            INSERT INTO ledger_entries (
                transaction_id, account_id, entry_type, currency,
                amount_usd, balance_before_usd, balance_after_usd, description, created_at
            ) VALUES (
                v_tx_id, p_source_account_id, 'credit', 'USD',
                p_amount_usd, v_src_balance - p_amount_usd, v_src_balance,
                'REVERSAL: ' || p_description, p_created_at + INTERVAL '12 minutes'
            );
        END IF;
    END IF;

    RETURN v_tx_id;
END;
$fn_exec$;

-- ============================================================================
-- 5. VISTAS ANALÍTICAS Y DE AUDITORÍA
-- ============================================================================

-- 5.1 Vista 360 del Cliente
CREATE OR REPLACE VIEW v_customer_360 AS
WITH account_rollup AS (
    SELECT
        a.user_id,
        COUNT(*) AS total_accounts,
        COALESCE(SUM(a.balance), 0.00) AS total_balance_usd,
        COALESCE(SUM(a.available_balance), 0.00) AS total_available_usd
    FROM accounts a
    GROUP BY a.user_id
),
card_rollup AS (
    SELECT
        a.user_id,
        COUNT(c.id) FILTER (WHERE c.status = 'active') AS active_cards
    FROM accounts a
    JOIN cards c ON c.account_id = a.id
    GROUP BY a.user_id
),
last_activity AS (
    SELECT
        ax.user_id,
        MAX(t.created_at) AS last_transaction_at
    FROM accounts ax
    JOIN transactions t ON ax.id IN (t.source_account_id, t.destination_account_id)
    GROUP BY ax.user_id
)
SELECT
    u.id AS user_id,
    u.first_name || ' ' || u.last_name AS full_name,
    u.email,
    u.status AS user_status,
    k.kyc_status,
    k.risk_level,
    k.state AS residence_state,
    k.annual_income_usd,
    COALESCE(ar.total_accounts, 0) AS total_accounts,
    COALESCE(ar.total_balance_usd, 0.00) AS total_balance_usd,
    COALESCE(ar.total_available_usd, 0.00) AS total_available_usd,
    COALESCE(cr.active_cards, 0) AS active_cards,
    la.last_transaction_at
FROM users u
LEFT JOIN kyc_profiles k ON k.user_id = u.id
LEFT JOIN account_rollup ar ON ar.user_id = u.id
LEFT JOIN card_rollup cr ON cr.user_id = u.id
LEFT JOIN last_activity la ON la.user_id = u.id;

-- 5.2 Flujo de Caja Mensual por Cuenta desde el Libro Contable
CREATE OR REPLACE VIEW v_account_monthly_cashflow AS
SELECT
    a.id AS account_id,
    a.account_number,
    a.account_type,
    u.email AS owner_email,
    DATE_TRUNC('month', le.created_at)::DATE AS month_start,
    COUNT(le.id) AS ledger_movements,
    COALESCE(SUM(le.amount_usd) FILTER (WHERE le.entry_type = 'credit'), 0.00) AS total_credits_usd,
    COALESCE(SUM(le.amount_usd) FILTER (WHERE le.entry_type = 'debit'), 0.00) AS total_debits_usd,
    COALESCE(SUM(CASE WHEN le.entry_type = 'credit' THEN le.amount_usd ELSE -le.amount_usd END), 0.00) AS net_cashflow_usd
FROM accounts a
JOIN users u ON u.id = a.user_id
JOIN ledger_entries le ON le.account_id = a.id
GROUP BY a.id, a.account_number, a.account_type, u.email, DATE_TRUNC('month', le.created_at)::DATE;

-- 5.3 Auditoría Contable
CREATE OR REPLACE VIEW v_ledger_audit_check AS
WITH ledger_sums AS (
    SELECT
        account_id,
        COUNT(*) AS entry_count,
        COALESCE(SUM(CASE WHEN entry_type = 'credit' THEN amount_usd ELSE -amount_usd END), 0.00) AS computed_ledger_balance
    FROM ledger_entries
    GROUP BY account_id
),
pending_holds AS (
    SELECT
        source_account_id AS account_id,
        COALESCE(SUM(amount_usd + fee_usd), 0.00) AS pending_debit_holds
    FROM transactions
    WHERE status = 'pending' AND source_account_id IS NOT NULL
    GROUP BY source_account_id
)
SELECT
    a.id AS account_id,
    a.account_number,
    a.account_type,
    a.balance AS account_balance_usd,
    COALESCE(ls.computed_ledger_balance, 0.00) AS ledger_net_balance_usd,
    a.available_balance AS account_available_usd,
    COALESCE(ph.pending_debit_holds, 0.00) AS pending_holds_usd,
    COALESCE(ls.entry_count, 0) AS ledger_entries_count,
    (
        a.balance = COALESCE(ls.computed_ledger_balance, 0.00)
        AND a.available_balance = (a.balance - COALESCE(ph.pending_debit_holds, 0.00))
    ) AS is_balanced
FROM accounts a
LEFT JOIN ledger_sums ls ON ls.account_id = a.id
LEFT JOIN pending_holds ph ON ph.account_id = a.id;

-- ============================================================================
-- 6. DATOS SEMILLA POR DEFECTO (SEED DATA MEDIANA EN USD)
-- ============================================================================
DO $seed_block$
DECLARE
    v_first_names TEXT[] := ARRAY[
        'Liam','Olivia','Noah','Emma','Oliver','Charlotte','James','Amelia','Elijah','Sophia',
        'Mateo','Isabella','Benjamin','Mia','Lucas','Evelyn','Henry','Harper','Theodore','Camila',
        'Daniel','Gianna','Sebastian','Abigail','Jack','Luna','Alexander','Ella','Owen','Elizabeth',
        'Samuel','Sofia','Jacob','Emily','Asher','Avery','Aiden','Mila','John','Scarlett'
    ];
    v_last_names TEXT[] := ARRAY[
        'Smith','Johnson','Williams','Brown','Jones','Garcia','Miller','Davis','Rodriguez','Martinez',
        'Hernandez','Lopez','Gonzalez','Wilson','Anderson','Thomas','Taylor','Moore','Jackson','Martin',
        'Lee','Perez','Thompson','White','Harris','Sanchez','Clark','Ramirez','Lewis','Robinson',
        'Walker','Young','Allen','King','Wright','Scott','Torres','Nguyen','Hill','Flores'
    ];
    v_cities TEXT[] := ARRAY[
        'New York','Austin','Miami','San Francisco','Chicago','Seattle','Boston','Denver',
        'Atlanta','Los Angeles','Charlotte','Phoenix','Dallas','San Diego','Portland'
    ];
    v_states TEXT[] := ARRAY[
        'NY','TX','FL','CA','IL','WA','MA','CO','GA','CA','NC','AZ','TX','CA','OR'
    ];
    v_zips TEXT[] := ARRAY[
        '10001','78701','33131','94105','60601','98101','02108','80202',
        '30303','90012','28202','85004','75201','92101','97204'
    ];
    v_occupations TEXT[] := ARRAY[
        'Software Engineer','Product Manager','Registered Nurse','Financial Analyst','Marketing Director',
        'Data Scientist','Civil Engineer','Graphic Designer','Operations Manager','Sales Executive',
        'Pharmacist','UX Researcher','Accountant','Consultant','Architect'
    ];
    v_ext_banks TEXT[] := ARRAY[
        'JPMorgan Chase','Bank of America','Wells Fargo','Citibank','Capital One','US Bank','PNC Bank'
    ];
    v_ext_routings TEXT[] := ARRAY[
        '021000021','026009593','121000248','021000089','051405515','091000022','043000096'
    ];
    v_employers TEXT[] := ARRAY[
        'Stripe Inc Payroll','Acme Corp Direct Dep','CloudScale Systems','Horizon Health Payroll',
        'Apex Logistics ACH','Veridian Consulting','NorthStar Media Inc','BluePeak Tech Payroll'
    ];
    v_merchants TEXT[] := ARRAY[
        'Amazon.com','Whole Foods Market','Trader Joe''s #142','Uber Technologies','Netflix.com',
        'Spotify USA','Apple Store Fifth Ave','Delta Air Lines','Starbucks Coffee','Shell Service Station',
        'Target Superstore','Con Edison Utilities','AT&T Wireless','Chipotle Mexican Grill',
        'Home Depot #0841','Costco Wholesale','CVS Pharmacy','Airbnb Payments','Lyft Ride','Sweetgreen'
    ];
    v_merch_cats TEXT[] := ARRAY[
        'shopping','groceries','groceries','travel','subscriptions',
        'subscriptions','shopping','travel','dining','travel',
        'shopping','utilities','utilities','dining',
        'shopping','groceries','shopping','travel','travel','dining'
    ];

    i                   INT;
    m                   INT;
    k                   INT;
    v_user_id           UUID;
    v_chk_id            UUID;
    v_sav_id            UUID;
    v_card_debit_id     UUID;
    v_card_credit_id    UUID;
    v_tx_id             UUID;
    v_fname             TEXT;
    v_lname             TEXT;
    v_loc_idx           INT;
    v_income            NUMERIC(18, 2);
    v_kyc_stat          kyc_status_enum;
    v_risk              risk_level_enum;
    v_ustatus           user_status_enum;
    v_acct_seq          BIGINT := 410000100001;
    v_pan_seq           BIGINT := 1001;
    v_created_ts        TIMESTAMPTZ;
    v_tx_ts             TIMESTAMPTZ;
    v_base_start        TIMESTAMPTZ := TIMESTAMPTZ '2025-12-10 09:00:00+00';
    v_amt               NUMERIC(18, 2);
    v_merch_idx         INT;
    v_avail_now         NUMERIC(18, 2);
    v_seed_pw_hash      TEXT;

    v_checking_ids      UUID[] := ARRAY[]::UUID[];
    v_savings_ids       UUID[] := ARRAY[]::UUID[];
    v_user_ids          UUID[] := ARRAY[]::UUID[];
    v_debit_cards       UUID[] := ARRAY[]::UUID[];

    rec_ben             RECORD;
    rec_card            RECORD;
BEGIN
    PERFORM setseed(0.42857);
    v_seed_pw_hash := crypt('SeedPass!2026', gen_salt('bf', 6));

    -- A. 5 USUARIOS DEMO DESTACADOS
    INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
    VALUES ('elena.martinez@novabank-demo.us', '+1-212-555-0101', crypt('DemoPass!2026', gen_salt('bf', 8)),
            'Elena', 'Martinez', 'active', v_base_start - INTERVAL '180 days')
    RETURNING id INTO v_user_id;
    v_user_ids := array_append(v_user_ids, v_user_id);

    INSERT INTO kyc_profiles (
        user_id, document_type, document_number, date_of_birth, country_code,
        address_line, city, state, postal_code, occupation, annual_income_usd,
        risk_level, kyc_status, verified_at, created_at
    ) VALUES (
        v_user_id, 'ssn', 'SSN-901-44-8821', DATE '1989-04-15', 'US',
        '742 Park Avenue Apt 11B', 'New York', 'NY', '10021', 'VP of Engineering', 235000.00,
        'low', 'verified', v_base_start - INTERVAL '179 days', v_base_start - INTERVAL '180 days'
    );

    INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
    VALUES ('marcus.vance@novabank-demo.us', '+1-512-555-0102', crypt('DemoPass!2026', gen_salt('bf', 8)),
            'Marcus', 'Vance', 'active', v_base_start - INTERVAL '150 days')
    RETURNING id INTO v_user_id;
    v_user_ids := array_append(v_user_ids, v_user_id);

    INSERT INTO kyc_profiles (
        user_id, document_type, document_number, date_of_birth, country_code,
        address_line, city, state, postal_code, occupation, annual_income_usd,
        risk_level, kyc_status, verified_at, created_at
    ) VALUES (
        v_user_id, 'driver_license', 'TX-DL-44982103', DATE '1993-09-22', 'US',
        '310 Congress Ave Suite 400', 'Austin', 'TX', '78701', 'Product Designer', 118000.00,
        'low', 'verified', v_base_start - INTERVAL '148 days', v_base_start - INTERVAL '150 days'
    );

    INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
    VALUES ('sofia.chen@novabank-demo.us', '+1-415-555-0103', crypt('DemoPass!2026', gen_salt('bf', 8)),
            'Sofia', 'Chen', 'active', v_base_start - INTERVAL '120 days')
    RETURNING id INTO v_user_id;
    v_user_ids := array_append(v_user_ids, v_user_id);

    INSERT INTO kyc_profiles (
        user_id, document_type, document_number, date_of_birth, country_code,
        address_line, city, state, postal_code, occupation, annual_income_usd,
        risk_level, kyc_status, verified_at, created_at
    ) VALUES (
        v_user_id, 'passport', 'P-US88392011', DATE '1991-12-03', 'US',
        '500 Howard Street', 'San Francisco', 'CA', '94105', 'AI Research Scientist', 195000.00,
        'medium', 'verified', v_base_start - INTERVAL '118 days', v_base_start - INTERVAL '120 days'
    );

    INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
    VALUES ('david.thorne@novabank-demo.us', '+1-305-555-0104', crypt('DemoPass!2026', gen_salt('bf', 8)),
            'David', 'Thorne', 'active', TIMESTAMPTZ '2026-11-20 14:20:00+00')
    RETURNING id INTO v_user_id;
    v_user_ids := array_append(v_user_ids, v_user_id);

    INSERT INTO kyc_profiles (
        user_id, document_type, document_number, date_of_birth, country_code,
        address_line, city, state, postal_code, occupation, annual_income_usd,
        risk_level, kyc_status, verified_at, created_at
    ) VALUES (
        v_user_id, 'driver_license', 'FL-DL-77281944', DATE '1997-06-19', 'US',
        '1200 Brickell Ave', 'Miami', 'FL', '33131', 'Real Estate Analyst', 86000.00,
        'medium', 'pending', NULL, TIMESTAMPTZ '2026-11-20 14:22:00+00'
    );

    INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
    VALUES ('lucas.herrera@novabank-demo.us', '+1-312-555-0105', crypt('DemoPass!2026', gen_salt('bf', 8)),
            'Lucas', 'Herrera', 'suspended', v_base_start - INTERVAL '90 days')
    RETURNING id INTO v_user_id;
    v_user_ids := array_append(v_user_ids, v_user_id);

    INSERT INTO kyc_profiles (
        user_id, document_type, document_number, date_of_birth, country_code,
        address_line, city, state, postal_code, occupation, annual_income_usd,
        risk_level, kyc_status, verified_at, created_at
    ) VALUES (
        v_user_id, 'passport', 'P-MX99201442', DATE '1986-02-11', 'US',
        '233 S Wacker Dr', 'Chicago', 'IL', '60606', 'Independent Trader', 142000.00,
        'high', 'verified', v_base_start - INTERVAL '88 days', v_base_start - INTERVAL '90 days'
    );

    -- B. 75 USUARIOS ADICIONALES
    FOR i IN 6..80 LOOP
        v_fname := v_first_names[1 + ((i * 7) % array_length(v_first_names, 1))];
        v_lname := v_last_names[1 + ((i * 11 + 3) % array_length(v_last_names, 1))];
        v_loc_idx := 1 + (i % array_length(v_cities, 1));
        v_created_ts := v_base_start - MAKE_INTERVAL(days => 95 - i, hours => i % 10);

        IF i IN (74, 75) THEN
            v_ustatus := 'suspended';
            v_kyc_stat := 'verified';
            v_risk := 'high';
        ELSIF i = 76 THEN
            v_ustatus := 'closed';
            v_kyc_stat := 'rejected';
            v_risk := 'high';
        ELSIF i >= 77 THEN
            v_ustatus := 'active';
            v_kyc_stat := 'rejected';
            v_risk := 'high';
        ELSIF i BETWEEN 68 AND 73 THEN
            v_ustatus := 'active';
            v_kyc_stat := 'pending';
            v_risk := 'medium';
        ELSE
            v_ustatus := 'active';
            v_kyc_stat := 'verified';
            v_risk := CASE WHEN i % 9 = 0 THEN 'medium'::risk_level_enum ELSE 'low'::risk_level_enum END;
        END IF;

        v_income := ROUND((36000 + ((i * 2713) % 185000))::NUMERIC, 2);

        INSERT INTO users (email, phone, password_hash, first_name, last_name, status, created_at)
        VALUES (
            LOWER(v_fname || '.' || v_lname || i::TEXT || '@example-mail.us'),
            '+1-' || LPAD((201 + (i * 3) % 700)::TEXT, 3, '0') || '-555-' || LPAD((1000 + i)::TEXT, 4, '0'),
            v_seed_pw_hash,
            v_fname,
            v_lname,
            v_ustatus,
            v_created_ts
        )
        RETURNING id INTO v_user_id;

        v_user_ids := array_append(v_user_ids, v_user_id);

        INSERT INTO kyc_profiles (
            user_id, document_type, document_number, date_of_birth, country_code,
            address_line, city, state, postal_code, occupation, annual_income_usd,
            risk_level, kyc_status, verified_at, created_at
        ) VALUES (
            v_user_id,
            CASE (i % 3)
                WHEN 0 THEN 'ssn'::document_type_enum
                WHEN 1 THEN 'driver_license'::document_type_enum
                ELSE 'passport'::document_type_enum
            END,
            'DOC-US-' || LPAD((100000 + i * 79)::TEXT, 7, '0'),
            DATE '1970-01-01' + ((i * 197) % 12000),
            'US',
            (100 + i * 13)::TEXT || ' ' || v_last_names[1 + (i % 20)] || ' Street',
            v_cities[v_loc_idx],
            v_states[v_loc_idx],
            v_zips[v_loc_idx],
            v_occupations[1 + (i % array_length(v_occupations, 1))],
            v_income,
            v_risk,
            v_kyc_stat,
            CASE WHEN v_kyc_stat = 'verified' THEN v_created_ts + INTERVAL '1 day' ELSE NULL END,
            v_created_ts
        );
    END LOOP;

    -- C. CUENTAS BANCARIAS EN USD Y TARJETAS
    FOR i IN 1..75 LOOP
        v_user_id := v_user_ids[i];

        INSERT INTO accounts (
            user_id, account_number, routing_number, account_type, alias,
            currency, balance, available_balance, overdraft_limit, status, opened_at
        ) VALUES (
            v_user_id,
            v_acct_seq::TEXT,
            '021000021',
            'checking',
            'Everyday USD Checking',
            'USD',
            0.00,
            0.00,
            CASE WHEN i <= 15 THEN 500.00 ELSE 0.00 END,
            CASE WHEN i IN (5, 74, 75) THEN 'frozen'::account_status_enum ELSE 'active'::account_status_enum END,
            v_base_start - INTERVAL '5 days'
        )
        RETURNING id INTO v_chk_id;

        v_acct_seq := v_acct_seq + 1;
        v_checking_ids := array_append(v_checking_ids, v_chk_id);

        INSERT INTO cards (
            account_id, card_type, network, masked_pan, last4, cardholder_name,
            exp_month, exp_year, credit_limit_usd, daily_limit_usd,
            is_contactless, international_enabled, status, issued_at
        )
        SELECT
            v_chk_id,
            'debit',
            CASE WHEN i % 2 = 0 THEN 'visa'::card_network_enum ELSE 'mastercard'::card_network_enum END,
            (CASE WHEN i % 2 = 0 THEN '4532' ELSE '5412' END) || '********' || LPAD(v_pan_seq::TEXT, 4, '0'),
            LPAD(v_pan_seq::TEXT, 4, '0'),
            UPPER(u.first_name || ' ' || u.last_name),
            1 + (i % 12),
            CASE WHEN i % 19 = 0 THEN 2025 ELSE 2028 + (i % 3) END,
            NULL,
            CASE WHEN i <= 10 THEN 5000.00 ELSE 2500.00 END,
            TRUE,
            (i % 5 <> 0),
            CASE
                WHEN i IN (5, 74, 75) THEN 'frozen'::card_status_enum
                WHEN i % 19 = 0 THEN 'expired'::card_status_enum
                WHEN i % 23 = 0 THEN 'cancelled'::card_status_enum
                ELSE 'active'::card_status_enum
            END,
            v_base_start - INTERVAL '4 days'
        FROM users u WHERE u.id = v_user_id
        RETURNING id INTO v_card_debit_id;

        v_pan_seq := v_pan_seq + 1;
        v_debit_cards := array_append(v_debit_cards, v_card_debit_id);

        IF i <= 43 AND i <> 4 AND i <> 5 THEN
            INSERT INTO cards (
                account_id, card_type, network, masked_pan, last4, cardholder_name,
                exp_month, exp_year, credit_limit_usd, daily_limit_usd,
                is_contactless, international_enabled, status, issued_at
            )
            SELECT
                v_chk_id,
                'credit',
                CASE WHEN i % 2 = 1 THEN 'visa'::card_network_enum ELSE 'mastercard'::card_network_enum END,
                (CASE WHEN i % 2 = 1 THEN '4916' ELSE '5289' END) || '********' || LPAD(v_pan_seq::TEXT, 4, '0'),
                LPAD(v_pan_seq::TEXT, 4, '0'),
                UPPER(u.first_name || ' ' || u.last_name),
                1 + ((i + 5) % 12),
                2029 + (i % 2),
                ROUND((3000 + (i * 450))::NUMERIC, 2),
                4000.00,
                TRUE,
                TRUE,
                CASE WHEN i % 14 = 0 THEN 'frozen'::card_status_enum ELSE 'active'::card_status_enum END,
                v_base_start - INTERVAL '3 days'
            FROM users u WHERE u.id = v_user_id
            RETURNING id INTO v_card_credit_id;

            v_pan_seq := v_pan_seq + 1;
        END IF;

        IF i <= 60 THEN
            INSERT INTO accounts (
                user_id, account_number, routing_number, account_type, alias,
                currency, balance, available_balance, overdraft_limit, status, opened_at
            ) VALUES (
                v_user_id,
                v_acct_seq::TEXT,
                '021000021',
                'savings',
                'High-Yield USD Savings',
                'USD',
                0.00,
                0.00,
                0.00,
                CASE WHEN i = 5 THEN 'frozen'::account_status_enum ELSE 'active'::account_status_enum END,
                v_base_start - INTERVAL '4 days'
            )
            RETURNING id INTO v_sav_id;

            v_acct_seq := v_acct_seq + 1;
            v_savings_ids := array_append(v_savings_ids, v_sav_id);
        END IF;
    END LOOP;

    -- D. BENEFICIARIOS INTERNOS Y EXTERNOS
    FOR i IN 1..65 LOOP
        INSERT INTO beneficiaries (
            user_id, alias, recipient_name, bank_name, routing_number,
            account_number, linked_account_id, currency, is_favorite, created_at
        )
        SELECT
            v_user_ids[i],
            u_dest.first_name || ' (NovaBank)',
            u_dest.first_name || ' ' || u_dest.last_name,
            'NovaBank USA',
            a_dest.routing_number,
            a_dest.account_number,
            a_dest.id,
            'USD',
            (i % 2 = 0),
            v_base_start + INTERVAL '2 days'
        FROM accounts a_dest
        JOIN users u_dest ON u_dest.id = a_dest.user_id
        WHERE a_dest.id = v_checking_ids[1 + ((i + 6) % 65)];

        INSERT INTO beneficiaries (
            user_id, alias, recipient_name, bank_name, routing_number,
            account_number, linked_account_id, currency, is_favorite, created_at
        ) VALUES (
            v_user_ids[i],
            CASE WHEN i % 3 = 0 THEN 'Landlord Rent' WHEN i % 3 = 1 THEN 'Family Support' ELSE 'Brokerage External' END,
            v_first_names[1 + ((i * 5) % 40)] || ' ' || v_last_names[1 + ((i * 9) % 40)],
            v_ext_banks[1 + (i % array_length(v_ext_banks, 1))],
            v_ext_routings[1 + (i % array_length(v_ext_routings, 1))],
            LPAD((8800100000 + i * 1379)::TEXT, 12, '0'),
            NULL,
            'USD',
            (i % 3 = 0),
            v_base_start + INTERVAL '3 days'
        );
    END LOOP;

    -- E.1 Depósitos iniciales
    FOR i IN 1..75 LOOP
        v_amt := ROUND((2200 + (i * 315) % 14500)::NUMERIC, 2);
        PERFORM fn_execute_transaction(
            NULL, v_checking_ids[i], NULL, NULL, 'deposit', 'transfer', v_amt, 0.00,
            'ACH External Funding', 'Initial account opening deposit', 'completed',
            v_base_start + MAKE_INTERVAL(mins => i % 24)
        );
    END LOOP;

    FOR i IN 1..60 LOOP
        v_amt := ROUND((3500 + (i * 640) % 28000)::NUMERIC, 2);
        PERFORM fn_execute_transaction(
            NULL, v_savings_ids[i], NULL, NULL, 'deposit', 'transfer', v_amt, 0.00,
            'ACH Savings Funding', 'Initial high-yield savings deposit', 'completed',
            v_base_start + MAKE_INTERVAL(hours => 2, mins => i % 30)
        );
    END LOOP;

    -- E.2 Ciclo de 12 meses
    FOR m IN 0..11 LOOP
        FOR i IN 1..65 LOOP
            v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 2, hours => 8 + (i % 4));
            v_amt := ROUND((2650 + ((i * 190 + m * 35) % 4800))::NUMERIC, 2);
            PERFORM fn_execute_transaction(
                NULL, v_checking_ids[i], NULL, NULL, 'deposit', 'payroll', v_amt, 0.00,
                v_employers[1 + (i % array_length(v_employers, 1))],
                'Direct Deposit Payroll - Cycle ' || (m + 1)::TEXT, 'completed', v_tx_ts
            );
        END LOOP;

        FOR i IN 1..30 LOOP
            v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 4, hours => 10);
            v_amt := ROUND((300 + (i * 25) % 600)::NUMERIC, 2);
            PERFORM fn_execute_transaction(
                v_checking_ids[i], v_savings_ids[i], NULL, NULL, 'p2p_transfer', 'transfer', v_amt, 0.00,
                NULL, 'Automated monthly transfer to High-Yield Savings', 'completed', v_tx_ts
            );
        END LOOP;

        FOR k IN 1..90 LOOP
            i := 1 + ((k * 3 + m) % 65);
            SELECT id, status INTO rec_card FROM cards WHERE id = v_debit_cards[i];
            IF rec_card.status = 'active' THEN
                v_merch_idx := 1 + ((k + m * 7) % array_length(v_merchants, 1));
                v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 5 + (k % 22), hours => 9 + (k % 12), mins => k % 55);
                v_amt := ROUND((12.40 + ((k * 17.35 + m * 8.10)::NUMERIC % 245.00)), 2);
                SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
                IF v_avail_now > (v_amt + 100.00) THEN
                    PERFORM fn_execute_transaction(
                        v_checking_ids[i], NULL, NULL, rec_card.id, 'card_purchase', v_merch_cats[v_merch_idx],
                        v_amt, 0.00, v_merchants[v_merch_idx], 'POS Purchase at ' || v_merchants[v_merch_idx],
                        'completed', v_tx_ts
                    );
                END IF;
            END IF;
        END LOOP;

        FOR k IN 1..15 LOOP
            i := 1 + ((k * 4 + m) % 60);
            SELECT id, linked_account_id, recipient_name
            INTO rec_ben
            FROM beneficiaries
            WHERE user_id = v_user_ids[i] AND linked_account_id IS NOT NULL
            LIMIT 1;
            IF rec_ben.id IS NOT NULL THEN
                v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 12 + (k % 14), hours => 15);
                v_amt := ROUND((45.00 + ((k * 33 + m * 19) % 380))::NUMERIC, 2);
                SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
                IF v_avail_now > (v_amt + 200.00) THEN
                    PERFORM fn_execute_transaction(
                        v_checking_ids[i], rec_ben.linked_account_id, rec_ben.id, NULL, 'p2p_transfer', 'transfer',
                        v_amt, 0.00, NULL, 'P2P Transfer to ' || rec_ben.recipient_name, 'completed', v_tx_ts
                    );
                END IF;
            END IF;
        END LOOP;

        FOR k IN 1..8 LOOP
            i := 1 + ((k * 7 + m * 2) % 55);
            SELECT id, recipient_name, bank_name
            INTO rec_ben
            FROM beneficiaries
            WHERE user_id = v_user_ids[i] AND linked_account_id IS NULL
            LIMIT 1;
            IF rec_ben.id IS NOT NULL THEN
                v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 18 + (k % 8), hours => 11);
                v_amt := ROUND((450.00 + ((k * 120 + m * 50) % 1400))::NUMERIC, 2);
                SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
                IF v_avail_now > (v_amt + 250.00) THEN
                    PERFORM fn_execute_transaction(
                        v_checking_ids[i], NULL, rec_ben.id, NULL, 'wire_transfer', 'transfer', v_amt, 15.00,
                        rec_ben.bank_name, 'Domestic Outgoing Wire to ' || rec_ben.recipient_name || ' (' || rec_ben.bank_name || ')',
                        'completed', v_tx_ts
                    );
                END IF;
            END IF;
        END LOOP;

        FOR k IN 1..8 LOOP
            i := 1 + ((k * 5 + m * 3) % 60);
            SELECT id, status INTO rec_card FROM cards WHERE id = v_debit_cards[i];
            IF rec_card.status = 'active' THEN
                v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 20 + (k % 7), hours => 17);
                v_amt := (2 + (k % 8)) * 20.00;
                SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
                IF v_avail_now > (v_amt + 100.00) THEN
                    PERFORM fn_execute_transaction(
                        v_checking_ids[i], NULL, NULL, rec_card.id, 'withdrawal', 'atm', v_amt,
                        CASE WHEN k % 2 = 0 THEN 2.50 ELSE 0.00 END,
                        'Allpoint / Chase ATM Network', 'ATM Cash Withdrawal', 'completed', v_tx_ts
                    );
                END IF;
            END IF;
        END LOOP;

        FOR k IN 1..4 LOOP
            i := 1 + ((k * 9 + m) % 50);
            v_tx_ts := v_base_start + MAKE_INTERVAL(days => m * 30 + 25, hours => 13);
            v_amt := ROUND((18.50 + (k * 14.25))::NUMERIC, 2);
            PERFORM fn_execute_transaction(
                NULL, v_checking_ids[i], NULL, v_debit_cards[i], 'refund', 'refund', v_amt, 0.00,
                'Amazon.com Refund', 'Merchant refund / Card cashback credit', 'completed', v_tx_ts
            );
        END LOOP;
    END LOOP;

    -- E.3 Casos operativos especiales
    FOR i IN 1..20 LOOP
        SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
        IF v_avail_now > 300.00 THEN
            PERFORM fn_execute_transaction(
                v_checking_ids[i], NULL, NULL, v_debit_cards[i], 'card_purchase', 'travel',
                ROUND((75.00 + i * 6.50)::NUMERIC, 2), 0.00, 'United Airlines Hold',
                'Pre-authorization reversed by merchant', 'reversed',
                TIMESTAMPTZ '2026-12-03 10:00:00+00' + MAKE_INTERVAL(hours => i)
            );
        END IF;
    END LOOP;

    FOR i IN 1..30 LOOP
        PERFORM fn_execute_transaction(
            v_checking_ids[i], NULL, NULL, v_debit_cards[i], 'card_purchase', 'shopping',
            ROUND((1850.00 + i * 110.00)::NUMERIC, 2), 0.00, 'Luxury Electronics Store',
            'Declined POS transaction: Exceeded daily security rule / CVV mismatch', 'failed',
            TIMESTAMPTZ '2026-12-05 14:00:00+00' + MAKE_INTERVAL(mins => i * 25)
        );
    END LOOP;

    FOR i IN 1..28 LOOP
        SELECT available_balance INTO v_avail_now FROM accounts WHERE id = v_checking_ids[i];
        v_amt := ROUND((24.99 + i * 4.20)::NUMERIC, 2);
        IF v_avail_now > (v_amt + 100.00) THEN
            PERFORM fn_execute_transaction(
                v_checking_ids[i], NULL, NULL, v_debit_cards[i], 'card_purchase', 'dining', v_amt, 0.00,
                'Uber Eats / Pending Auth', 'Pending card authorization awaiting settlement', 'pending',
                TIMESTAMPTZ '2026-12-08 11:00:00+00' + MAKE_INTERVAL(mins => i * 4)
            );
        END IF;
    END LOOP;

    -- F. SESIONES DE USUARIO
    FOR i IN 1..80 LOOP
        FOR k IN 1..4 LOOP
            v_tx_ts := TIMESTAMPTZ '2026-11-01 08:00:00+00' + MAKE_INTERVAL(days => i % 35, hours => k * 5);
            INSERT INTO user_sessions (
                user_id, ip_address, user_agent, device_type, location_city,
                is_successful, failure_reason, login_at, logout_at
            ) VALUES (
                v_user_ids[i],
                ('73.' || (10 + (i % 200))::TEXT || '.' || (1 + k * 23)::TEXT || '.' || (15 + (i * 3) % 220)::TEXT)::INET,
                CASE ((i + k) % 3)
                    WHEN 0 THEN 'NovaBank-iOS/4.12.0 (iPhone 16 Pro; iOS 19.1)'
                    WHEN 1 THEN 'NovaBank-Android/4.11.2 (Pixel 9; Android 16)'
                    ELSE 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 Safari/605.1.15'
                END,
                CASE ((i + k) % 3)
                    WHEN 0 THEN 'ios'::device_type_enum
                    WHEN 1 THEN 'android'::device_type_enum
                    ELSE 'web'::device_type_enum
                END,
                v_cities[1 + ((i + k) % array_length(v_cities, 1))],
                NOT (k = 4 AND i % 6 = 0),
                CASE WHEN (k = 4 AND i % 6 = 0) THEN 'Invalid MFA verification code' ELSE NULL END,
                v_tx_ts,
                CASE WHEN (k = 4 AND i % 6 = 0) THEN NULL WHEN k = 4 THEN NULL ELSE v_tx_ts + MAKE_INTERVAL(mins => 12 + (i % 45)) END
            );
        END LOOP;
    END LOOP;

    -- G. NOTIFICACIONES
    INSERT INTO notifications (user_id, transaction_id, channel, category, title, message, is_read, created_at)
    SELECT
        a.user_id,
        t.id,
        CASE
            WHEN t.status = 'failed' THEN 'sms'::notification_channel_enum
            WHEN t.amount_usd >= 1000 THEN 'email'::notification_channel_enum
            ELSE 'push'::notification_channel_enum
        END,
        CASE
            WHEN t.status = 'failed' THEN 'security'::notification_category_enum
            ELSE 'transaction'::notification_category_enum
        END,
        CASE
            WHEN t.status = 'failed' THEN 'Declined Card Transaction Alert'
            WHEN t.tx_type = 'wire_transfer' THEN 'Outgoing Wire Sent (USD ' || t.amount_usd::TEXT || ')'
            WHEN t.tx_type = 'deposit' THEN 'Direct Deposit Received (USD ' || t.amount_usd::TEXT || ')'
            ELSE 'Purchase Alert (USD ' || t.amount_usd::TEXT || ')'
        END,
        CASE
            WHEN t.status = 'failed' THEN 'We blocked a USD ' || t.amount_usd::TEXT || ' charge at ' || COALESCE(t.merchant_name, 'Merchant') || '.'
            ELSE t.description || ' for USD ' || t.amount_usd::TEXT || ' (' || t.reference_code || ').'
        END,
        (t.created_at < TIMESTAMPTZ '2026-11-25 00:00:00+00'),
        t.created_at + INTERVAL '5 seconds'
    FROM transactions t
    JOIN accounts a ON a.id = COALESCE(t.source_account_id, t.destination_account_id)
    ORDER BY t.created_at DESC
    LIMIT 330;

    INSERT INTO notifications (user_id, transaction_id, channel, category, title, message, is_read, created_at)
    SELECT
        u.id,
        NULL,
        'email',
        'kyc',
        CASE k.kyc_status
            WHEN 'verified' THEN 'Identity Verification Approved'
            WHEN 'pending' THEN 'Documents Under Review'
            ELSE 'Action Required: Identity Verification'
        END,
        CASE k.kyc_status
            WHEN 'verified' THEN 'Welcome to NovaBank USA! Your USD accounts and transfers are fully enabled.'
            WHEN 'pending' THEN 'We received your KYC profile and our compliance team is reviewing it.'
            ELSE 'We could not verify your identity documents. Please contact support.'
        END,
        (k.kyc_status = 'verified'),
        k.created_at + INTERVAL '2 hours'
    FROM users u
    JOIN kyc_profiles k ON k.user_id = u.id;

    IF EXISTS (SELECT 1 FROM v_ledger_audit_check WHERE NOT is_balanced) THEN
        RAISE EXCEPTION 'Error de integridad contable: al menos una cuenta no cuadra con ledger_entries';
    END IF;
END;
$seed_block$;

COMMIT;
