"""
05_consultas_redis.py
---------------------
UNEWEB · Nivel 3 · Sesión 4: Python + NoSQL (Redis)

Script didáctico que se conecta a Redis, crea información usando distintas
estructuras de datos (Strings, Hashes, Lists y Sorted Sets) y la muestra
en consola.
"""

import os  # Importa el módulo os para leer variables de entorno del sistema
from pathlib import Path  # Importa Path para construir rutas de archivos de forma segura

import pandas as pd  # Importa pandas para mostrar resultados tabulares (DataFrames)
import redis  # Importa el cliente oficial de Redis para Python (redis-py)
from dotenv import load_dotenv  # Importa load_dotenv para cargar variables desde el archivo .env

pd.set_option("display.max_columns", None)  # Configura pandas para mostrar todas las columnas sin ocultarlas
pd.set_option("display.width", 140)  # Ajusta el ancho máximo de impresión en consola a 140 caracteres


def print_section(title: str) -> None:  # Define una función auxiliar para imprimir encabezados visuales
    print("\n" + "=" * 80)  # Imprime una línea separadora superior de 80 signos igual
    print(f"  {title}")  # Imprime el título de la sección con sangría
    print("=" * 80)  # Imprime una línea separadora inferior de 80 signos igual


def create_redis_client() -> redis.Redis:  # Crea y devuelve una conexión a Redis usando variables de entorno
    redis_url = (os.getenv("REDIS_URL") or "").strip()  # Lee la URL de conexión (ej. redis://localhost:6379/0)
    if redis_url:
        return redis.from_url(redis_url, decode_responses=True)  # decodifica respuestas automáticamente a str

    return redis.Redis(
        host=os.getenv("REDIS_HOST", "localhost"),  # Host por defecto: servidor local
        port=int(os.getenv("REDIS_PORT", "6379")),  # Puerto estándar de Redis: 6379
        db=int(os.getenv("REDIS_DB", "0")),  # Base lógica por defecto: 0
        password=os.getenv("REDIS_PASSWORD") or None,  # Contraseña opcional si el servidor la requiere
        decode_responses=True,  # Devuelve cadenas Python (str) en lugar de bytes
    )


def main() -> None:  # Define la función principal: crear datos en Redis y consultarlos
    env_path = Path(__file__).resolve().parent / ".env"  # Ubica el archivo .env en la misma carpeta del script
    load_dotenv(dotenv_path=env_path)  # Carga las variables definidas en .env hacia os.environ

    client = create_redis_client()  # Inicializa el cliente de Redis

    try:
        client.ping()  # Verifica que el servidor Redis esté activo y respondiendo
    except redis.RedisError as exc:
        print(f"Error al conectar con Redis: {exc}")
        print(
            "Verifica que Redis esté encendido (por ejemplo `brew services start redis` o `redis-server`) "
            "y que REDIS_URL en .env sea correcto."
        )
        return

    print("Connected to Redis -> NovaBank (USD)")  # Confirma la conexión exitosa en consola

    # ------------------------------------------------------------------------
    # 1. Strings (clave -> valor simple y clave con expiración TTL)
    # ------------------------------------------------------------------------
    print_section("1. Strings: configuración y sesión temporal con TTL")

    client.set("novabank:config:currency", "USD")  # Crea una clave simple de tipo String
    client.setex("novabank:session:usr_1001", 300, "active")  # Crea una clave con expiración de 300 segundos

    currency = client.get("novabank:config:currency")  # Lee el valor almacenado en la clave
    session_status = client.get("novabank:session:usr_1001")  # Lee el estado de la sesión
    session_ttl = client.ttl("novabank:session:usr_1001")  # Consulta los segundos restantes de vida (TTL)

    print(f"Moneda configurada : {currency}")
    print(f"Sesión usr_1001    : {session_status} (expira en {session_ttl} s)")

    # ------------------------------------------------------------------------
    # 2. Hashes (objetos/registros con campos y valores)
    # ------------------------------------------------------------------------
    print_section("2. Hashes: perfiles de clientes almacenados en Redis")

    customers = {
        "novabank:user:1001": {
            "id": "1001",
            "full_name": "Elena Vargas",
            "email": "elena.vargas@novabank.test",
            "tier": "premium",
            "balance_usd": "18450.75",
        },
        "novabank:user:1002": {
            "id": "1002",
            "full_name": "Carlos Mendoza",
            "email": "carlos.mendoza@novabank.test",
            "tier": "standard",
            "balance_usd": "6240.00",
        },
        "novabank:user:1003": {
            "id": "1003",
            "full_name": "Sofia Rojas",
            "email": "sofia.rojas@novabank.test",
            "tier": "premium",
            "balance_usd": "29100.50",
        },
    }

    for key, profile in customers.items():
        client.hset(key, mapping=profile)  # Crea o actualiza el Hash del cliente en Redis

    loaded_customers = [client.hgetall(key) for key in customers]  # Recupera todos los campos de cada Hash
    customers_df = pd.DataFrame(loaded_customers)  # Convierte la lista de diccionarios a DataFrame
    print(customers_df.to_string(index=False))  # Muestra la tabla de clientes en consola

    # ------------------------------------------------------------------------
    # 3. Lists (listas ordenadas de eventos / transacciones recientes)
    # ------------------------------------------------------------------------
    print_section("3. Lists: últimas transacciones registradas")

    tx_key = "novabank:recent_tx"
    client.delete(tx_key)  # Limpia la lista previa para evitar duplicados al re-ejecutar el script
    client.rpush(
        tx_key,
        "TX-9001 | +2500.00 USD | Deposito nomina",
        "TX-9002 | -145.50 USD  | Pago servicios",
        "TX-9003 | -89.99 USD   | Compra comercio",
        "TX-9004 | +600.00 USD  | Transferencia recibida",
    )  # Inserta elementos al final de la lista en Redis

    recent_tx = client.lrange(tx_key, 0, -1)  # Lee todos los elementos de la lista (del primero al último)
    for idx, tx in enumerate(recent_tx, start=1):
        print(f"  {idx}. {tx}")

    # ------------------------------------------------------------------------
    # 4. Sorted Sets (ranking ordenado automáticamente por puntaje)
    # ------------------------------------------------------------------------
    print_section("4. Sorted Sets: ranking de clientes por saldo (USD)")

    ranking_key = "novabank:ranking:balances"
    client.zadd(
        ranking_key,
        {
            "Elena Vargas": 18450.75,
            "Carlos Mendoza": 6240.00,
            "Sofia Rojas": 29100.50,
        },
    )  # Crea un Sorted Set ordenado por saldo

    top_balances = client.zrevrange(ranking_key, 0, -1, withscores=True)  # Obtiene el ranking de mayor a menor
    ranking_df = pd.DataFrame(top_balances, columns=["customer", "balance_usd"])  # Convierte a DataFrame
    print(ranking_df.to_string(index=False))  # Imprime el ranking ordenado en consola

    client.close()  # Cierra la conexión con Redis


if __name__ == "__main__":  # Punto de entrada cuando el archivo se ejecuta directamente
    main()  # Ejecuta la función principal
