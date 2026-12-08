"""
01_consultas_postgres.py
------------------------
UNEWEB · Nivel 3 · Sesión 4: Python + SQL (PostgreSQL)

Script didáctico que consume la base de datos local NovaBank (USD) en PostgreSQL.
Ejecuta exactamente las mismas 6 consultas que los scripts de MySQL y MongoDB.
"""

import os  # Importa el módulo os para leer variables de entorno del sistema
from pathlib import Path  # Importa Path para construir rutas de archivos de forma segura

import pandas as pd  # Importa pandas para manipular y mostrar resultados en tablas (DataFrames)
from dotenv import load_dotenv  # Importa load_dotenv para cargar credenciales desde el archivo .env
from sqlalchemy import create_engine, text  # Importa create_engine para la conexión y text para SQL seguro

pd.set_option("display.max_columns", None)  # Configura pandas para mostrar todas las columnas sin ocultarlas
pd.set_option("display.width", 140)  # Ajusta el ancho máximo de impresión en consola a 140 caracteres


def print_section(title: str) -> None:  # Define una función auxiliar para imprimir encabezados visuales
    print("\n" + "=" * 80)  # Imprime una línea separadora superior de 80 signos igual
    print(f"  {title}")  # Imprime el título de la consulta con sangría
    print("=" * 80)  # Imprime una línea separadora inferior de 80 signos igual


def main() -> None:  # Define la función principal que ejecuta todas las consultas
    env_path = Path(__file__).resolve().parent / ".env"  # Ubica el archivo .env en la misma carpeta del script
    load_dotenv(dotenv_path=env_path)  # Carga las variables definidas en .env hacia os.environ

    postgres_url = os.environ["POSTGRES_URL"]  # Obtiene la cadena de conexión de PostgreSQL desde .env
    engine = create_engine(postgres_url, pool_pre_ping=True)  # Crea el motor SQLAlchemy verificando conexión activa

    print("Connected to local PostgreSQL -> NovaBank (USD)")  # Confirma en consola el inicio de la ejecución

    # ------------------------------------------------------------------------
    # Consulta 1: Conteo general de registros por tabla
    # ------------------------------------------------------------------------
    print_section("1. Table record count summary (PostgreSQL)")  # Muestra el encabezado de la consulta 1
    summary_query = text("""
        SELECT 'users' AS entity, COUNT(*) AS total_records FROM users
        UNION ALL SELECT 'kyc_profiles', COUNT(*) FROM kyc_profiles
        UNION ALL SELECT 'accounts', COUNT(*) FROM accounts
        UNION ALL SELECT 'cards', COUNT(*) FROM cards
        UNION ALL SELECT 'transactions', COUNT(*) FROM transactions
        UNION ALL SELECT 'ledger_entries', COUNT(*) FROM ledger_entries
        UNION ALL SELECT 'notifications', COUNT(*) FROM notifications
    """)  # Define la consulta SQL que cuenta los registros de cada tabla principal
    summary_df = pd.read_sql_query(summary_query, con=engine)  # Ejecuta la consulta y guarda el resultado en DataFrame
    print(summary_df.to_string(index=False))  # Imprime la tabla en consola ocultando el índice numérico de pandas

    # ------------------------------------------------------------------------
    # Consulta 2: Top 10 clientes activos con KYC verificado por ingreso anual
    # ------------------------------------------------------------------------
    print_section("2. Top 10 active verified customers by annual income")  # Muestra el encabezado de la consulta 2
    customers_query = text("""
        SELECT
            u.first_name || ' ' || u.last_name AS full_name,
            u.email,
            k.city || ', ' || k.state AS location,
            k.occupation,
            k.annual_income_usd,
            k.risk_level
        FROM users u
        JOIN kyc_profiles k ON k.user_id = u.id
        WHERE u.status = :user_status
          AND k.kyc_status = :kyc_status
        ORDER BY k.annual_income_usd DESC
        LIMIT 10
    """)  # Define la consulta SQL parametrizada (protegida contra SQL Injection) uniendo usuarios y KYC
    customer_params = {"user_status": "active", "kyc_status": "verified"}  # Define los parámetros seguros para el filtro WHERE
    customers_df = pd.read_sql_query(customers_query, con=engine, params=customer_params)  # Ejecuta la consulta con parámetros
    print(customers_df.to_string(index=False))  # Muestra el listado de los 10 clientes con mayor ingreso anual

    # ------------------------------------------------------------------------
    # Consulta 3: Top 10 cuentas bancarias activas (USD) con mayor saldo
    # ------------------------------------------------------------------------
    print_section("3. Top 10 active USD accounts by balance")  # Muestra el encabezado de la consulta 3
    accounts_query = text("""
        SELECT
            a.account_number,
            a.account_type,
            u.first_name || ' ' || u.last_name AS account_holder,
            a.balance AS balance_usd,
            a.available_balance AS available_usd,
            a.status
        FROM accounts a
        JOIN users u ON u.id = a.user_id
        WHERE a.status = :account_status
        ORDER BY a.balance DESC
        LIMIT 10
    """)  # Define la consulta SQL para listar las 10 cuentas activas con mayor saldo y su titular
    account_params = {"account_status": "active"}  # Define el parámetro de estado activo de la cuenta
    accounts_df = pd.read_sql_query(accounts_query, con=engine, params=account_params)  # Ejecuta la consulta en PostgreSQL
    print(accounts_df.to_string(index=False))  # Imprime el resultado tabular de las cuentas en consola

    assert not accounts_df.empty, "No active accounts found."  # Valida que la consulta devolvió al menos una fila
    assert (accounts_df["balance_usd"] >= 0).all(), "Unexpected negative balance found."  # Valida que no haya saldos negativos

    # ------------------------------------------------------------------------
    # Consulta 4: Transacciones completadas agrupadas por tipo
    # ------------------------------------------------------------------------
    print_section("4. Completed transactions by type (USD)")  # Muestra el encabezado de la consulta 4
    tx_by_type_query = text("""
        SELECT
            tx_type,
            COUNT(*) AS tx_count,
            ROUND(SUM(amount_usd), 2) AS total_amount_usd,
            ROUND(AVG(amount_usd), 2) AS avg_ticket_usd
        FROM transactions
        WHERE status = :tx_status
        GROUP BY tx_type
        ORDER BY total_amount_usd DESC
    """)  # Define la consulta SQL de agregación por tipo de transacción (conteo, suma y promedio)
    tx_status_params = {"tx_status": "completed"}  # Define el parámetro para filtrar solo transacciones completadas
    tx_by_type_df = pd.read_sql_query(tx_by_type_query, con=engine, params=tx_status_params)  # Ejecuta la consulta agrupada
    print(tx_by_type_df.to_string(index=False))  # Muestra el resumen financiero por tipo de transacción

    # ------------------------------------------------------------------------
    # Consulta 5: Compras con tarjeta completadas agrupadas por categoría
    # ------------------------------------------------------------------------
    print_section("5. Completed card purchases by category (USD)")  # Muestra el encabezado de la consulta 5
    card_category_query = text("""
        SELECT
            category,
            COUNT(*) AS purchase_count,
            ROUND(SUM(amount_usd), 2) AS total_spent_usd
        FROM transactions
        WHERE tx_type = :tx_type
          AND status = :tx_status
        GROUP BY category
        ORDER BY total_spent_usd DESC
    """)  # Define la consulta SQL que agrupa compras con tarjeta por categoría de gasto
    card_params = {"tx_type": "card_purchase", "tx_status": "completed"}  # Define los filtros seguros de tipo y estado
    card_category_df = pd.read_sql_query(card_category_query, con=engine, params=card_params)  # Ejecuta la consulta en BD
    print(card_category_df.to_string(index=False))  # Imprime el gasto total en USD por cada categoría

    # ------------------------------------------------------------------------
    # Consulta 6: Últimas 10 transacciones pendientes o fallidas
    # ------------------------------------------------------------------------
    print_section("6. Latest 10 pending or failed transactions")  # Muestra el encabezado de la consulta 6
    alerts_query = text("""
        SELECT
            reference_code,
            status,
            tx_type,
            amount_usd,
            merchant_name,
            created_at
        FROM transactions
        WHERE status IN ('pending', 'failed')
        ORDER BY created_at DESC
        LIMIT 10
    """)  # Define la consulta SQL para obtener las 10 alertas recientes (pendientes o fallidas)
    alerts_df = pd.read_sql_query(alerts_query, con=engine)  # Ejecuta la consulta y carga las alertas en un DataFrame
    print(alerts_df.to_string(index=False))  # Muestra las últimas 10 transacciones en estado de alerta

    engine.dispose()  # Cierra limpiamente el pool de conexiones hacia PostgreSQL
    print("\nPostgreSQL queries completed and validated successfully.")  # Confirma la finalización exitosa del script


if __name__ == "__main__":  # Verifica que el archivo se ejecute directamente como programa principal
    main()  # Invoca la función principal
