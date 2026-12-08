"""
cargar_mysql_y_mongodb.py
-------------------------
UNEWEB · Nivel 3 · Sesión 4 · Plataforma Bancaria Digital (NovaBank USD)

Migra la base de datos bancaria NovaBank (ya creada en PostgreSQL local)
hacia:
  1. MySQL local   (esquema relacional completo + vistas + datos exactos)
  2. MongoDB local (colecciones documentales + perfil KYC embebido + índices)

Uso:
  .venv/bin/python cargar_mysql_y_mongodb.py                  # Carga MySQL y MongoDB
  .venv/bin/python cargar_mysql_y_mongodb.py --solo mysql     # Solo MySQL
  .venv/bin/python cargar_mysql_y_mongodb.py --solo mongodb   # Solo MongoDB
"""

import argparse
import logging
import os
import sys
from datetime import date, datetime, timezone
from decimal import Decimal
from pathlib import Path
from urllib.parse import urlparse, urlunparse

from dotenv import load_dotenv
from pymongo import MongoClient
from sqlalchemy import create_engine, text

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)-7s | %(message)s",
    datefmt="%H:%M:%S",
)
logger = logging.getLogger("loader_novabank")

# Orden respetando dependencias de claves foráneas
TABLAS_EN_ORDEN = [
    "users",
    "kyc_profiles",
    "user_sessions",
    "accounts",
    "cards",
    "beneficiaries",
    "transactions",
    "ledger_entries",
    "notifications",
]


# ============================================================================
# LECTURA DESDE POSTGRESQL LOCAL (FUENTE DE VERDAD)
# ============================================================================
def leer_desde_postgres() -> dict[str, list[dict]]:
    pg_url = os.getenv("POSTGRES_URL")
    if not pg_url:
        raise ValueError("Falta POSTGRES_URL en el archivo .env")

    logger.info("Leyendo datos de NovaBank desde PostgreSQL local...")
    engine = create_engine(pg_url, pool_pre_ping=True)
    datos: dict[str, list[dict]] = {}

    with engine.connect() as conn:
        for tabla in TABLAS_EN_ORDEN:
            if tabla == "user_sessions":
                sql = text("""
                    SELECT id::text, user_id::text, host(ip_address) AS ip_address,
                           user_agent, device_type::text, location_city,
                           is_successful, failure_reason, login_at, logout_at
                    FROM user_sessions
                """)
            else:
                sql = text(f"SELECT * FROM {tabla}")

            rows = conn.execute(sql).mappings().all()
            datos[tabla] = [dict(r) for r in rows]
            logger.info("  %-16s -> %4d registros leídos", tabla, len(datos[tabla]))

    engine.dispose()
    return datos


# ============================================================================
# 1. CARGA EN MYSQL LOCAL
# ============================================================================
def _asegurar_bd_mysql(mysql_url: str) -> None:
    parsed = urlparse(mysql_url)
    db_name = parsed.path.lstrip("/")
    if not db_name:
        raise ValueError("MYSQL_URL debe incluir el nombre de la base de datos (ej. /novabank)")

    server_url = urlunparse(parsed._replace(path="/"))
    engine_srv = create_engine(server_url, pool_pre_ping=True)
    with engine_srv.begin() as conn:
        conn.execute(
            text(
                f"CREATE DATABASE IF NOT EXISTS `{db_name}` "
                "CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
            )
        )
    engine_srv.dispose()


def _normalizar_valor_mysql(val):
    if val is None:
        return None
    if isinstance(val, datetime):
        if val.tzinfo is not None:
            return val.astimezone(timezone.utc).replace(tzinfo=None)
        return val
    if isinstance(val, (date, Decimal, int, float, bool, str)):
        return val
    return str(val)


def cargar_mysql(datos: dict[str, list[dict]]) -> None:
    mysql_url = os.getenv("MYSQL_URL")
    if not mysql_url:
        raise ValueError("Falta MYSQL_URL en el archivo .env")

    logger.info("Preparando base de datos en MySQL local...")
    _asegurar_bd_mysql(mysql_url)
    engine = create_engine(mysql_url, pool_pre_ping=True)

    ddl_statements = [
        "SET FOREIGN_KEY_CHECKS = 0",
        "DROP VIEW IF EXISTS v_ledger_audit_check",
        "DROP VIEW IF EXISTS v_account_monthly_cashflow",
        "DROP VIEW IF EXISTS v_customer_360",
        "DROP TABLE IF EXISTS notifications",
        "DROP TABLE IF EXISTS ledger_entries",
        "DROP TABLE IF EXISTS transactions",
        "DROP TABLE IF EXISTS beneficiaries",
        "DROP TABLE IF EXISTS cards",
        "DROP TABLE IF EXISTS accounts",
        "DROP TABLE IF EXISTS user_sessions",
        "DROP TABLE IF EXISTS kyc_profiles",
        "DROP TABLE IF EXISTS users",
        "SET FOREIGN_KEY_CHECKS = 1",
        """
        CREATE TABLE users (
            id              CHAR(36) PRIMARY KEY,
            email           VARCHAR(255) NOT NULL UNIQUE,
            phone           VARCHAR(30) NOT NULL UNIQUE,
            password_hash   TEXT NOT NULL,
            first_name      VARCHAR(100) NOT NULL,
            last_name       VARCHAR(100) NOT NULL,
            status          ENUM('active', 'suspended', 'closed') NOT NULL DEFAULT 'active',
            created_at      DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            updated_at      DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
            INDEX idx_users_status (status)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE kyc_profiles (
            id                  CHAR(36) PRIMARY KEY,
            user_id             CHAR(36) NOT NULL UNIQUE,
            document_type       ENUM('ssn', 'passport', 'driver_license', 'national_id') NOT NULL,
            document_number     VARCHAR(50) NOT NULL,
            date_of_birth       DATE NOT NULL,
            country_code        CHAR(2) NOT NULL DEFAULT 'US',
            address_line        VARCHAR(255) NOT NULL,
            city                VARCHAR(100) NOT NULL,
            state               VARCHAR(100) NOT NULL,
            postal_code         VARCHAR(20) NOT NULL,
            occupation          VARCHAR(120) NOT NULL,
            annual_income_usd   DECIMAL(18, 2) NOT NULL,
            risk_level          ENUM('low', 'medium', 'high') NOT NULL DEFAULT 'low',
            kyc_status          ENUM('pending', 'verified', 'rejected') NOT NULL DEFAULT 'pending',
            verified_at         DATETIME(6) NULL,
            created_at          DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            UNIQUE KEY uq_kyc_document (document_type, document_number, country_code),
            INDEX idx_kyc_status_risk (kyc_status, risk_level),
            CONSTRAINT fk_kyc_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE user_sessions (
            id              CHAR(36) PRIMARY KEY,
            user_id         CHAR(36) NOT NULL,
            ip_address      VARCHAR(45) NOT NULL,
            user_agent      TEXT NOT NULL,
            device_type     ENUM('ios', 'android', 'web') NOT NULL,
            location_city   VARCHAR(100) NULL,
            is_successful   BOOLEAN NOT NULL DEFAULT TRUE,
            failure_reason  VARCHAR(150) NULL,
            login_at        DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            logout_at       DATETIME(6) NULL,
            INDEX idx_sessions_user_login (user_id, login_at),
            CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE accounts (
            id                  CHAR(36) PRIMARY KEY,
            user_id             CHAR(36) NOT NULL,
            account_number      CHAR(12) NOT NULL UNIQUE,
            routing_number      CHAR(9) NOT NULL DEFAULT '021000021',
            account_type        ENUM('checking', 'savings') NOT NULL,
            alias               VARCHAR(100) NOT NULL,
            currency            CHAR(3) NOT NULL DEFAULT 'USD',
            balance             DECIMAL(18, 2) NOT NULL DEFAULT 0.00,
            available_balance   DECIMAL(18, 2) NOT NULL DEFAULT 0.00,
            overdraft_limit     DECIMAL(18, 2) NOT NULL DEFAULT 0.00,
            status              ENUM('active', 'frozen', 'closed') NOT NULL DEFAULT 'active',
            opened_at           DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            closed_at           DATETIME(6) NULL,
            INDEX idx_accounts_user_id (user_id),
            INDEX idx_accounts_status_type (status, account_type),
            CONSTRAINT fk_accounts_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE cards (
            id                      CHAR(36) PRIMARY KEY,
            account_id              CHAR(36) NOT NULL,
            card_type               ENUM('debit', 'credit') NOT NULL,
            network                 ENUM('visa', 'mastercard') NOT NULL,
            masked_pan              VARCHAR(19) NOT NULL UNIQUE,
            last4                   CHAR(4) NOT NULL,
            cardholder_name         VARCHAR(150) NOT NULL,
            exp_month               SMALLINT NOT NULL,
            exp_year                SMALLINT NOT NULL,
            credit_limit_usd        DECIMAL(18, 2) NULL,
            daily_limit_usd         DECIMAL(18, 2) NOT NULL DEFAULT 2500.00,
            is_contactless          BOOLEAN NOT NULL DEFAULT TRUE,
            international_enabled   BOOLEAN NOT NULL DEFAULT TRUE,
            status                  ENUM('active', 'frozen', 'expired', 'cancelled') NOT NULL DEFAULT 'active',
            issued_at               DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            INDEX idx_cards_account_id (account_id),
            INDEX idx_cards_status (status),
            CONSTRAINT fk_cards_account FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE beneficiaries (
            id                  CHAR(36) PRIMARY KEY,
            user_id             CHAR(36) NOT NULL,
            alias               VARCHAR(100) NOT NULL,
            recipient_name      VARCHAR(150) NOT NULL,
            bank_name           VARCHAR(120) NOT NULL,
            routing_number      CHAR(9) NOT NULL,
            account_number      VARCHAR(20) NOT NULL,
            linked_account_id   CHAR(36) NULL,
            currency            CHAR(3) NOT NULL DEFAULT 'USD',
            is_favorite         BOOLEAN NOT NULL DEFAULT FALSE,
            created_at          DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            UNIQUE KEY uq_user_beneficiary_account (user_id, routing_number, account_number),
            INDEX idx_beneficiaries_user_id (user_id),
            INDEX idx_beneficiaries_linked_acct (linked_account_id),
            CONSTRAINT fk_ben_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
            CONSTRAINT fk_ben_linked_account FOREIGN KEY (linked_account_id) REFERENCES accounts(id) ON DELETE SET NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE transactions (
            id                      CHAR(36) PRIMARY KEY,
            reference_code          VARCHAR(32) NOT NULL UNIQUE,
            source_account_id       CHAR(36) NULL,
            destination_account_id  CHAR(36) NULL,
            beneficiary_id          CHAR(36) NULL,
            card_id                 CHAR(36) NULL,
            tx_type                 ENUM('deposit', 'withdrawal', 'p2p_transfer', 'wire_transfer', 'card_purchase', 'fee', 'refund') NOT NULL,
            category                ENUM('payroll', 'groceries', 'dining', 'travel', 'utilities', 'subscriptions', 'shopping', 'transfer', 'atm', 'fee', 'refund') NOT NULL,
            currency                CHAR(3) NOT NULL DEFAULT 'USD',
            amount_usd              DECIMAL(18, 2) NOT NULL,
            fee_usd                 DECIMAL(18, 2) NOT NULL DEFAULT 0.00,
            merchant_name           VARCHAR(150) NULL,
            description             VARCHAR(255) NOT NULL,
            status                  ENUM('pending', 'completed', 'failed', 'reversed') NOT NULL DEFAULT 'completed',
            created_at              DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            processed_at            DATETIME(6) NULL,
            INDEX idx_tx_source_created (source_account_id, created_at),
            INDEX idx_tx_dest_created (destination_account_id, created_at),
            INDEX idx_tx_status_type (status, tx_type),
            INDEX idx_tx_card_id (card_id),
            INDEX idx_tx_created_at (created_at),
            CONSTRAINT fk_tx_src_account FOREIGN KEY (source_account_id) REFERENCES accounts(id) ON DELETE RESTRICT,
            CONSTRAINT fk_tx_dst_account FOREIGN KEY (destination_account_id) REFERENCES accounts(id) ON DELETE RESTRICT,
            CONSTRAINT fk_tx_beneficiary FOREIGN KEY (beneficiary_id) REFERENCES beneficiaries(id) ON DELETE SET NULL,
            CONSTRAINT fk_tx_card FOREIGN KEY (card_id) REFERENCES cards(id) ON DELETE SET NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE ledger_entries (
            id                  CHAR(36) PRIMARY KEY,
            entry_seq           BIGINT NOT NULL UNIQUE AUTO_INCREMENT,
            transaction_id      CHAR(36) NOT NULL,
            account_id          CHAR(36) NOT NULL,
            entry_type          ENUM('debit', 'credit') NOT NULL,
            currency            CHAR(3) NOT NULL DEFAULT 'USD',
            amount_usd          DECIMAL(18, 2) NOT NULL,
            balance_before_usd  DECIMAL(18, 2) NOT NULL,
            balance_after_usd   DECIMAL(18, 2) NOT NULL,
            description         VARCHAR(255) NOT NULL,
            created_at          DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            INDEX idx_ledger_account_seq (account_id, entry_seq),
            INDEX idx_ledger_transaction_id (transaction_id),
            INDEX idx_ledger_created_at (created_at),
            CONSTRAINT fk_ledger_tx FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE RESTRICT,
            CONSTRAINT fk_ledger_account FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE RESTRICT
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
        """
        CREATE TABLE notifications (
            id              CHAR(36) PRIMARY KEY,
            user_id         CHAR(36) NOT NULL,
            transaction_id  CHAR(36) NULL,
            channel         ENUM('push', 'email', 'sms') NOT NULL,
            category        ENUM('transaction', 'security', 'kyc', 'account') NOT NULL,
            title           VARCHAR(160) NOT NULL,
            message         TEXT NOT NULL,
            is_read         BOOLEAN NOT NULL DEFAULT FALSE,
            created_at      DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
            INDEX idx_notifications_user_unread (user_id, is_read, created_at),
            CONSTRAINT fk_notif_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
            CONSTRAINT fk_notif_tx FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE SET NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """,
    ]

    views_ddl = [
        """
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
                SUM(CASE WHEN c.status = 'active' THEN 1 ELSE 0 END) AS active_cards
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
            CONCAT(u.first_name, ' ', u.last_name) AS full_name,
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
        LEFT JOIN last_activity la ON la.user_id = u.id
        """,
        """
        CREATE OR REPLACE VIEW v_account_monthly_cashflow AS
        SELECT
            a.id AS account_id,
            a.account_number,
            a.account_type,
            u.email AS owner_email,
            STR_TO_DATE(DATE_FORMAT(le.created_at, '%Y-%m-01'), '%Y-%m-%d') AS month_start,
            COUNT(le.id) AS ledger_movements,
            COALESCE(SUM(CASE WHEN le.entry_type = 'credit' THEN le.amount_usd ELSE 0.00 END), 0.00) AS total_credits_usd,
            COALESCE(SUM(CASE WHEN le.entry_type = 'debit' THEN le.amount_usd ELSE 0.00 END), 0.00) AS total_debits_usd,
            COALESCE(SUM(CASE WHEN le.entry_type = 'credit' THEN le.amount_usd ELSE -le.amount_usd END), 0.00) AS net_cashflow_usd
        FROM accounts a
        JOIN users u ON u.id = a.user_id
        JOIN ledger_entries le ON le.account_id = a.id
        GROUP BY a.id, a.account_number, a.account_type, u.email, STR_TO_DATE(DATE_FORMAT(le.created_at, '%Y-%m-01'), '%Y-%m-%d')
        """,
        """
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
        LEFT JOIN pending_holds ph ON ph.account_id = a.id
        """,
    ]

    with engine.begin() as conn:
        for stmt in ddl_statements:
            conn.execute(text(stmt))

        for tabla in TABLAS_EN_ORDEN:
            filas = datos[tabla]
            if not filas:
                continue
            cols = list(filas[0].keys())
            col_list = ", ".join(f"`{c}`" for c in cols)
            placeholders = ", ".join(f":{c}" for c in cols)
            insert_sql = text(f"INSERT INTO `{tabla}` ({col_list}) VALUES ({placeholders})")

            lote_normalizado = [
                {k: _normalizar_valor_mysql(v) for k, v in fila.items()}
                for fila in filas
            ]
            for inicio in range(0, len(lote_normalizado), 500):
                conn.execute(insert_sql, lote_normalizado[inicio : inicio + 500])

        for view_sql in views_ddl:
            conn.execute(text(view_sql))

        descuadradas = conn.execute(
            text("SELECT COUNT(*) FROM v_ledger_audit_check WHERE is_balanced = 0")
        ).scalar()
        if descuadradas:
            raise RuntimeError(f"Auditoría MySQL falló: {descuadradas} cuentas descuadradas")

    engine.dispose()
    logger.info(
        "MySQL cargado con éxito -> %d tablas y 3 vistas (auditoría contable 100%% cuadrada).",
        len(TABLAS_EN_ORDEN),
    )


# ============================================================================
# 2. CARGA EN MONGODB LOCAL (Modelo documental)
# ============================================================================
def _normalizar_valor_mongo(val):
    if val is None:
        return None
    if isinstance(val, Decimal):
        return float(val)
    if isinstance(val, datetime):
        return val
    if isinstance(val, date):
        return datetime(val.year, val.month, val.day, tzinfo=timezone.utc)
    if isinstance(val, (int, float, bool, str)):
        return val
    return str(val)


def cargar_mongodb(datos: dict[str, list[dict]]) -> None:
    mongo_uri = os.getenv("MONGO_URI", "mongodb://localhost:27017/")
    mongo_db_name = os.getenv("MONGO_DB", "novabank")

    logger.info("Conectando a MongoDB local (%s)...", mongo_uri)
    client = MongoClient(mongo_uri, serverSelectionTimeoutMS=5000)
    client.admin.command("ping")
    db = client[mongo_db_name]

    kyc_por_usuario = {
        str(k["user_id"]): {
            key: _normalizar_valor_mongo(val)
            for key, val in k.items()
            if key not in ("id", "user_id")
        }
        for k in datos["kyc_profiles"]
    }

    for tabla in TABLAS_EN_ORDEN:
        db[tabla].drop()
        docs = []
        for fila in datos[tabla]:
            doc = {k: _normalizar_valor_mongo(v) for k, v in fila.items()}
            doc["_id"] = doc["id"]
            if tabla == "users" and doc["id"] in kyc_por_usuario:
                doc["kyc_profile"] = kyc_por_usuario[doc["id"]]
            docs.append(doc)

        if docs:
            db[tabla].insert_many(docs)

    db["users"].create_index("email", unique=True)
    db["users"].create_index("status")
    db["accounts"].create_index("user_id")
    db["accounts"].create_index("account_number", unique=True)
    db["cards"].create_index("account_id")
    db["transactions"].create_index([("status", 1), ("tx_type", 1)])
    db["transactions"].create_index([("created_at", -1)])
    db["ledger_entries"].create_index([("account_id", 1), ("entry_seq", -1)])
    db["notifications"].create_index([("user_id", 1), ("is_read", 1)])

    client.close()
    logger.info(
        "MongoDB cargado con éxito -> base '%s' con %d colecciones (incluye kyc_profile embebido en users).",
        mongo_db_name,
        len(TABLAS_EN_ORDEN),
    )


def main() -> None:
    env_path = Path(__file__).resolve().parent / ".env"
    load_dotenv(dotenv_path=env_path)

    parser = argparse.ArgumentParser(
        description="Carga la base de datos bancaria NovaBank (USD) en MySQL y MongoDB locales."
    )
    parser.add_argument(
        "--solo",
        choices=["todos", "mysql", "mongodb"],
        default="todos",
        help="Gestor destino a cargar (por defecto: todos).",
    )
    args = parser.parse_args()

    datos = leer_desde_postgres()

    motores = {
        "mysql": cargar_mysql,
        "mongodb": cargar_mongodb,
    }
    a_ejecutar = list(motores.keys()) if args.solo == "todos" else [args.solo]

    errores = []
    for nombre in a_ejecutar:
        try:
            motores[nombre](datos)
        except Exception as exc:
            logger.error("Error cargando %s: %s", nombre.upper(), exc)
            errores.append(nombre)

    if errores:
        logger.warning("Finalizado con errores en: %s", ", ".join(errores))
        sys.exit(1)

    logger.info("Carga de NovaBank completada al 100%%.")


if __name__ == "__main__":
    main()
