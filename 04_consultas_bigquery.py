"""
04_consultas_bigquery.py
------------------------
UNEWEB · Nivel 3 · Sesión 4: Python + SQL (Google BigQuery)

Script didáctico que se conecta a Google BigQuery para realizar únicamente
dos operaciones (sin insertar datos):
1. Crear una tabla con su esquema (y el dataset si aún no existe).
2. Consultar la tabla creada.

Autenticación soportada (en orden de prioridad):
1. Variable `GOOGLE_APPLICATION_CREDENTIALS` en `.env` apuntando al archivo JSON
   de una Service Account de GCP.
2. Application Default Credentials (ADC), configuradas previamente con:
   `gcloud auth application-default login`
"""

import os  # Importa el módulo os para leer variables de entorno del sistema
from pathlib import Path  # Importa Path para construir rutas de archivos de forma segura

import pandas as pd  # Importa pandas para mostrar resultados tabulares (DataFrames)
from dotenv import load_dotenv  # Importa load_dotenv para cargar variables desde el archivo .env
from google.auth.exceptions import DefaultCredentialsError  # Maneja errores cuando faltan credenciales de GCP
from google.cloud import bigquery  # Importa el cliente oficial de Google Cloud BigQuery

pd.set_option("display.max_columns", None)  # Configura pandas para mostrar todas las columnas sin ocultarlas
pd.set_option("display.width", 140)  # Ajusta el ancho máximo de impresión en consola a 140 caracteres


def print_section(title: str) -> None:  # Define una función auxiliar para imprimir encabezados visuales
    print("\n" + "=" * 80)  # Imprime una línea separadora superior de 80 signos igual
    print(f"  {title}")  # Imprime el título del paso con sangría
    print("=" * 80)  # Imprime una línea separadora inferior de 80 signos igual


def create_bigquery_client() -> bigquery.Client:  # Crea y devuelve un cliente autenticado de BigQuery
    project_id = os.getenv("GCP_PROJECT_ID") or None  # Lee el ID del proyecto GCP (opcional si está en las credenciales)
    credentials_path = os.getenv("GOOGLE_APPLICATION_CREDENTIALS")  # Lee la ruta al JSON de la Service Account

    if credentials_path:  # Si el usuario definió una ruta de credenciales en .env
        resolved_path = Path(credentials_path).expanduser()  # Expande ~ si existe en la ruta
        if not resolved_path.is_file():  # Verifica que el archivo JSON realmente exista
            raise FileNotFoundError(
                f"No se encontró el archivo de credenciales en: {resolved_path}"
            )
        return bigquery.Client.from_service_account_json(  # Crea el cliente usando el archivo JSON de la Service Account
            str(resolved_path),
            project=project_id,
        )

    return bigquery.Client(project=project_id)  # Usa Application Default Credentials (ADC) si no hay archivo JSON


def resolve_table_id(client: bigquery.Client) -> tuple[str, str]:
    """Resuelve (dataset_full_id, table_full_id) desde variables de entorno."""
    raw_table = (os.getenv("BQ_TABLE") or "test").strip().strip("`")  # Nombre de tabla (o dataset.tabla / proyecto.dataset.tabla)
    default_dataset = (os.getenv("BQ_DATASET") or "ejercicios_python").strip()  # Dataset por defecto si BQ_TABLE no lo incluye

    parts = raw_table.split(".")  # Separa por puntos para detectar el formato indicado
    if len(parts) == 3:
        project_id, dataset_id, table_name = parts
    elif len(parts) == 2:
        project_id = client.project
        dataset_id, table_name = parts
    elif len(parts) == 1:
        project_id = client.project
        dataset_id = default_dataset
        table_name = parts[0]
    else:
        raise ValueError(
            f"Formato inválido para BQ_TABLE='{raw_table}'. "
            "Usa 'tabla', 'dataset.tabla' o 'proyecto.dataset.tabla'."
        )

    return f"{project_id}.{dataset_id}", f"{project_id}.{dataset_id}.{table_name}"


def main() -> None:  # Define la función principal: 1) crear tabla, 2) consultar tabla
    env_path = Path(__file__).resolve().parent / ".env"  # Ubica el archivo .env en la misma carpeta del script
    load_dotenv(dotenv_path=env_path)  # Carga las variables definidas en .env hacia os.environ

    try:
        client = create_bigquery_client()  # Inicializa la conexión con Google BigQuery
    except (DefaultCredentialsError, FileNotFoundError) as exc:
        print(f"Error de autenticación en BigQuery: {exc}")
        print(
            "Configura GOOGLE_APPLICATION_CREDENTIALS en .env o ejecuta:\n"
            "  gcloud auth application-default login"
        )
        return

    location = (os.getenv("BQ_LOCATION") or "US").strip()  # Región del dataset en BigQuery (por defecto US)
    dataset_full_id, table_full_id = resolve_table_id(client)  # Obtiene los identificadores completos

    print(f"Connected to Google BigQuery -> Project: {client.project}")  # Confirma el proyecto activo en consola

    # ------------------------------------------------------------------------
    # Paso 1: Crear el dataset (si no existe) y crear la tabla (sin insertar datos)
    # ------------------------------------------------------------------------
    print_section(f"1. Crear tabla en BigQuery ({table_full_id})")

    dataset = bigquery.Dataset(dataset_full_id)  # Define la referencia al dataset
    dataset.location = location  # Asigna la ubicación geográfica del dataset
    client.create_dataset(dataset, exists_ok=True)  # Crea el dataset si todavía no existe

    schema = [  # Define el esquema (columnas y tipos) de la tabla
        bigquery.SchemaField("id", "INT64", mode="REQUIRED"),
        bigquery.SchemaField("nombre", "STRING", mode="REQUIRED"),
        bigquery.SchemaField("correo", "STRING", mode="NULLABLE"),
        bigquery.SchemaField("fecha_creacion", "TIMESTAMP", mode="NULLABLE"),
    ]

    table = bigquery.Table(table_full_id, schema=schema)  # Crea el objeto tabla con su esquema
    created_table = client.create_table(table, exists_ok=True)  # Crea la tabla en BigQuery (sin insertar filas)

    print(f"Tabla lista: {created_table.full_table_id}")
    print(f"Columnas: {[field.name for field in created_table.schema]}")
    print(f"Filas actuales: {created_table.num_rows}")

    # ------------------------------------------------------------------------
    # Paso 2: Consultar la tabla creada
    # ------------------------------------------------------------------------
    print_section(f"2. Consultar tabla creada ({table_full_id})")

    query = f"SELECT * FROM `{table_full_id}` LIMIT 10"  # Consulta SQL sobre la tabla recién creada
    query_job = client.query(query, location=location)  # Ejecuta la consulta en la misma región del dataset
    result_df = query_job.to_dataframe()  # Convierte el resultado a un DataFrame de pandas

    if result_df.empty:
        print("Consulta ejecutada correctamente. La tabla está vacía (0 registros).")
        print(f"Columnas devueltas: {list(result_df.columns)}")
    else:
        print(result_df.to_string(index=False))

    client.close()  # Cierra el cliente de BigQuery liberando recursos de red


if __name__ == "__main__":  # Punto de entrada cuando el archivo se ejecuta directamente
    main()  # Ejecuta la función principal
