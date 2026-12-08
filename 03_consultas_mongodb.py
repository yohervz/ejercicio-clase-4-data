"""
03_consultas_mongodb.py
-----------------------
UNEWEB · Nivel 3 · Sesión 4: Python + NoSQL (MongoDB)

Script didáctico que consume la base de datos local NovaBank (USD) en MongoDB.
Ejecuta exactamente las mismas 6 consultas que los scripts de PostgreSQL y MySQL.
"""

import os  # Importa el módulo os para leer variables de entorno del sistema
from pathlib import Path  # Importa Path para construir rutas de archivos de forma segura

import pandas as pd  # Importa pandas para presentar los documentos BSON como tablas limpias
from dotenv import load_dotenv  # Importa load_dotenv para cargar credenciales desde el archivo .env
from pymongo import DESCENDING, MongoClient  # Importa el cliente de MongoDB y la constante de orden descendente

pd.set_option("display.max_columns", None)  # Configura pandas para mostrar todas las columnas sin ocultarlas
pd.set_option("display.width", 140)  # Ajusta el ancho máximo de impresión en consola a 140 caracteres


def print_section(title: str) -> None:  # Define una función auxiliar para imprimir encabezados visuales
    print("\n" + "=" * 80)  # Imprime una línea separadora superior de 80 signos igual
    print(f"  {title}")  # Imprime el título de la consulta con sangría
    print("=" * 80)  # Imprime una línea separadora inferior de 80 signos igual


def main() -> None:  # Define la función principal que ejecuta todas las consultas
    env_path = Path(__file__).resolve().parent / ".env"  # Ubica el archivo .env en la misma carpeta del script
    load_dotenv(dotenv_path=env_path)  # Carga las variables definidas en .env hacia os.environ

    mongo_uri = os.getenv("MONGO_URI", "mongodb://localhost:27017/")  # Obtiene la URI local de MongoDB desde .env
    mongo_db_name = os.getenv("MONGO_DB", "novabank")  # Obtiene el nombre de la base de datos MongoDB desde .env

    client = MongoClient(mongo_uri, serverSelectionTimeoutMS=5000)  # Crea la conexión al servidor MongoDB con timeout de 5s
    client.admin.command("ping")  # Envía un comando ping para comprobar que el servidor MongoDB responde
    db = client[mongo_db_name]  # Selecciona la base de datos novabank

    print(f"Connected to local MongoDB -> Database '{mongo_db_name}' (NovaBank USD)")  # Confirma conexión en consola

    # ------------------------------------------------------------------------
    # Consulta 1: Conteo general de documentos por colección
    # ------------------------------------------------------------------------
    print_section("1. Collection document count summary (MongoDB)")  # Muestra el encabezado de la consulta 1
    collection_names = [  # Define la lista de las 7 colecciones principales a contar
        "users",  # Colección de usuarios
        "kyc_profiles",  # Colección de perfiles KYC
        "accounts",  # Colección de cuentas bancarias
        "cards",  # Colección de tarjetas
        "transactions",  # Colección de transacciones
        "ledger_entries",  # Colección del libro contable
        "notifications",  # Colección de notificaciones
    ]  # Cierra la lista de nombres de colecciones
    summary_rows = [  # Construye una lista de diccionarios con el nombre y conteo de cada colección
        {"entity": name, "total_records": db[name].count_documents({})}  # Cuenta todos los documentos de la colección
        for name in collection_names  # Recorre cada nombre de colección en la lista
    ]  # Cierra la comprensión de lista
    summary_df = pd.DataFrame(summary_rows)  # Convierte la lista de conteos en un DataFrame de pandas
    print(summary_df.to_string(index=False))  # Imprime la tabla de conteos en consola sin índice

    # ------------------------------------------------------------------------
    # Consulta 2: Top 10 clientes activos con KYC verificado por ingreso anual
    # ------------------------------------------------------------------------
    print_section("2. Top 10 active verified customers by annual income")  # Muestra el encabezado de la consulta 2
    customer_filter = {"status": "active", "kyc_profile.kyc_status": "verified"}  # Filtra usuarios activos y KYC verificado
    customer_projection = {  # Selecciona únicamente los campos necesarios (proyección)
        "_id": 0,  # Excluye el identificador interno _id
        "first_name": 1,  # Incluye el nombre del cliente
        "last_name": 1,  # Incluye el apellido del cliente
        "email": 1,  # Incluye el correo electrónico
        "kyc_profile.city": 1,  # Incluye la ciudad desde el subdocumento embebido
        "kyc_profile.state": 1,  # Incluye el estado desde el subdocumento embebido
        "kyc_profile.occupation": 1,  # Incluye la ocupación del perfil KYC
        "kyc_profile.annual_income_usd": 1,  # Incluye el ingreso anual en USD
        "kyc_profile.risk_level": 1,  # Incluye el nivel de riesgo asignado
    }  # Cierra la proyección de campos
    customer_cursor = (  # Ejecuta la consulta find ordenada y limitada a 10 resultados
        db["users"]  # Apunta a la colección users
        .find(customer_filter, customer_projection)  # Aplica filtro y proyección
        .sort("kyc_profile.annual_income_usd", DESCENDING)  # Ordena de mayor a menor ingreso anual
        .limit(10)  # Limita la salida a los 10 primeros documentos
    )  # Cierra la cadena de consulta
    customer_rows = [  # Aplana cada documento JSON en una fila con las mismas columnas que SQL
        {
            "full_name": f"{doc['first_name']} {doc['last_name']}",  # Concatena nombre y apellido
            "email": doc["email"],  # Extrae el correo del usuario
            "location": f"{doc['kyc_profile']['city']}, {doc['kyc_profile']['state']}",  # Une ciudad y estado
            "occupation": doc["kyc_profile"]["occupation"],  # Extrae la ocupación
            "annual_income_usd": doc["kyc_profile"]["annual_income_usd"],  # Extrae el ingreso anual en USD
            "risk_level": doc["kyc_profile"]["risk_level"],  # Extrae el nivel de riesgo
        }
        for doc in customer_cursor  # Itera sobre los documentos devueltos por el cursor
    ]  # Cierra la lista de filas aplanadas
    customers_df = pd.DataFrame(customer_rows)  # Convierte las filas a DataFrame para mostrarlas en tabla
    print(customers_df.to_string(index=False))  # Imprime los 10 clientes con mayor ingreso anual

    # ------------------------------------------------------------------------
    # Consulta 3: Top 10 cuentas bancarias activas (USD) con mayor saldo
    # ------------------------------------------------------------------------
    print_section("3. Top 10 active USD accounts by balance")  # Muestra el encabezado de la consulta 3
    user_name_by_id = {  # Crea un diccionario auxiliar {user_id: nombre_completo} para cruzar el titular
        doc["id"]: f"{doc['first_name']} {doc['last_name']}"  # Mapea el ID de usuario a su nombre completo
        for doc in db["users"].find({}, {"_id": 0, "id": 1, "first_name": 1, "last_name": 1})  # Lee solo id y nombres
    }  # Cierra el mapa auxiliar de usuarios
    account_cursor = (  # Consulta las 10 cuentas activas con mayor saldo
        db["accounts"]  # Apunta a la colección accounts
        .find(  # Aplica filtro de cuentas activas y selecciona columnas requeridas
            {"status": "active"},  # Filtra solo cuentas con estado active
            {"_id": 0, "user_id": 1, "account_number": 1, "account_type": 1, "balance": 1, "available_balance": 1, "status": 1},  # Proyección
        )
        .sort("balance", DESCENDING)  # Ordena por saldo de mayor a menor
        .limit(10)  # Limita el resultado a las 10 cuentas principales
    )  # Cierra la consulta de cuentas
    account_rows = [  # Construye las filas con exactamente los mismos nombres de columna que SQL
        {
            "account_number": doc["account_number"],  # Número de cuenta de 12 dígitos
            "account_type": doc["account_type"],  # Tipo de cuenta (checking o savings)
            "account_holder": user_name_by_id.get(doc["user_id"], "Unknown"),  # Nombre completo del titular
            "balance_usd": doc["balance"],  # Saldo contable actual en USD
            "available_usd": doc["available_balance"],  # Saldo disponible en USD
            "status": doc["status"],  # Estado actual de la cuenta
        }
        for doc in account_cursor  # Recorre cada cuenta devuelta por MongoDB
    ]  # Cierra la lista de filas
    accounts_df = pd.DataFrame(account_rows)  # Convierte la lista de cuentas en un DataFrame
    print(accounts_df.to_string(index=False))  # Imprime el Top 10 de cuentas en consola

    assert not accounts_df.empty, "No active accounts found."  # Valida que existan cuentas activas
    assert (accounts_df["balance_usd"] >= 0).all(), "Unexpected negative balance found."  # Valida saldos no negativos

    # ------------------------------------------------------------------------
    # Consulta 4: Transacciones completadas agrupadas por tipo
    # ------------------------------------------------------------------------
    print_section("4. Completed transactions by type (USD)")  # Muestra el encabezado de la consulta 4
    tx_by_type_pipeline = [  # Define un pipeline de agregación simple ($match -> $group -> $sort)
        {"$match": {"status": "completed"}},  # Filtra únicamente transacciones completadas
        {
            "$group": {  # Agrupa los documentos por tipo de transacción
                "_id": "$tx_type",  # Usa tx_type como clave de agrupación
                "tx_count": {"$sum": 1},  # Cuenta el número de transacciones por tipo
                "total_amount_usd": {"$sum": "$amount_usd"},  # Suma el monto total en USD
                "avg_ticket_usd": {"$avg": "$amount_usd"},  # Calcula el monto promedio en USD
            }
        },
        {"$sort": {"total_amount_usd": -1}},  # Ordena de mayor a menor monto total
    ]  # Cierra el pipeline de agregación
    tx_by_type_rows = list(db["transactions"].aggregate(tx_by_type_pipeline))  # Ejecuta el pipeline en MongoDB
    tx_by_type_df = pd.DataFrame(tx_by_type_rows).rename(columns={"_id": "tx_type"})  # Renombra _id a tx_type
    tx_by_type_df["total_amount_usd"] = tx_by_type_df["total_amount_usd"].round(2)  # Redondea el total a 2 decimales
    tx_by_type_df["avg_ticket_usd"] = tx_by_type_df["avg_ticket_usd"].round(2)  # Redondea el promedio a 2 decimales
    print(tx_by_type_df.to_string(index=False))  # Imprime el resumen financiero por tipo

    # ------------------------------------------------------------------------
    # Consulta 5: Compras con tarjeta completadas agrupadas por categoría
    # ------------------------------------------------------------------------
    print_section("5. Completed card purchases by category (USD)")  # Muestra el encabezado de la consulta 5
    card_category_pipeline = [  # Define el pipeline de agregación para compras con tarjeta
        {"$match": {"tx_type": "card_purchase", "status": "completed"}},  # Filtra compras con tarjeta completadas
        {
            "$group": {  # Agrupa las compras por categoría de gasto
                "_id": "$category",  # Usa category como clave de agrupación
                "purchase_count": {"$sum": 1},  # Cuenta cuántas compras hubo por categoría
                "total_spent_usd": {"$sum": "$amount_usd"},  # Suma el total gastado en USD
            }
        },
        {"$sort": {"total_spent_usd": -1}},  # Ordena de mayor a menor gasto total
    ]  # Cierra el pipeline de categorías
    card_category_rows = list(db["transactions"].aggregate(card_category_pipeline))  # Ejecuta el pipeline en MongoDB
    card_category_df = pd.DataFrame(card_category_rows).rename(columns={"_id": "category"})  # Renombra _id a category
    card_category_df["total_spent_usd"] = card_category_df["total_spent_usd"].round(2)  # Redondea a 2 decimales
    print(card_category_df.to_string(index=False))  # Imprime el gasto por categoría en consola

    # ------------------------------------------------------------------------
    # Consulta 6: Últimas 10 transacciones pendientes o fallidas
    # ------------------------------------------------------------------------
    print_section("6. Latest 10 pending or failed transactions")  # Muestra el encabezado de la consulta 6
    alerts_filter = {"status": {"$in": ["pending", "failed"]}}  # Filtra transacciones cuyo estado sea pending o failed
    alerts_projection = {  # Selecciona solo los campos relevantes de la alerta
        "_id": 0,  # Excluye _id
        "reference_code": 1,  # Incluye el código de referencia bancaria
        "status": 1,  # Incluye el estado (pending o failed)
        "tx_type": 1,  # Incluye el tipo de transacción
        "amount_usd": 1,  # Incluye el monto en USD
        "merchant_name": 1,  # Incluye el comercio asociado
        "created_at": 1,  # Incluye la fecha y hora de creación
    }  # Cierra la proyección de alertas
    alerts_rows = list(  # Convierte el cursor de resultados en lista de diccionarios
        db["transactions"]  # Apunta a la colección transactions
        .find(alerts_filter, alerts_projection)  # Aplica filtro y proyección
        .sort("created_at", DESCENDING)  # Ordena de la más reciente a la más antigua
        .limit(10)  # Limita el resultado a las últimas 10 alertas
    )  # Cierra la consulta de alertas
    alerts_columns = ["reference_code", "status", "tx_type", "amount_usd", "merchant_name", "created_at"]  # Orden fijo de columnas
    alerts_df = pd.DataFrame(alerts_rows)[alerts_columns]  # Crea el DataFrame respetando el mismo orden de columnas que SQL
    print(alerts_df.to_string(index=False))  # Imprime las últimas 10 alertas en consola

    client.close()  # Cierra limpiamente la conexión del cliente MongoDB
    print("\nMongoDB queries completed and validated successfully.")  # Confirma la finalización exitosa del script


if __name__ == "__main__":  # Verifica que el archivo se ejecute directamente como programa principal
    main()  # Invoca la función principal
