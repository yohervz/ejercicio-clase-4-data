# NovaBank USD · Python + PostgreSQL, MySQL y MongoDB

Proyecto práctico basado en el **Nivel 3 · Sesión 4 (UNEWEB)**: consumo y consulta de una base de datos bancaria digital (`NovaBank USD`) desde Python sobre tres gestores locales (**PostgreSQL**, **MySQL** y **MongoDB**), sin Docker.

## Estructura del proyecto

- `cargar_mysql_y_mongodb.py` — Migra el esquema y los datos de NovaBank desde PostgreSQL local hacia MySQL y MongoDB (incluye vistas contables en MySQL y `kyc_profile` embebido en MongoDB).
- `01_consultas_postgres.py` — 6 consultas útiles en **PostgreSQL** (`SQLAlchemy` + `text()` parametrizado + `pandas.read_sql_query()` + validaciones `assert`).
- `02_consultas_mysql.py` — Las mismas 6 consultas en **MySQL** (`SQLAlchemy` + `PyMySQL` + `pandas`).
- `03_consultas_mongodb.py` — Las mismas 6 consultas en **MongoDB** (`pymongo` con `count_documents`, `find` y `aggregate` + `pandas`).
- `requirements.txt` — Dependencias de Python.
- `.env.example` — Plantilla de variables de entorno locales.

> Todos los scripts usan nomenclatura en inglés en el código y comentarios en español línea por línea con fines didácticos.

## Requisitos previos (locales)

- Python 3.10+
- PostgreSQL local (con la base de datos bancaria NovaBank cargada)
- MySQL local
- MongoDB Community Server local (`mongod`)

## Instalación y configuración

1. Crea y activa el entorno virtual:
   ```bash
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -r requirements.txt
   ```

2. Crea tu archivo `.env` a partir de la plantilla y ajusta tus credenciales locales:
   ```bash
   cp .env.example .env
   ```

3. Carga los datos en MySQL y MongoDB desde tu PostgreSQL local:
   ```bash
   python cargar_mysql_y_mongodb.py
   ```

## Ejecución de los scripts de consulta

```bash
python 01_consultas_postgres.py
python 02_consultas_mysql.py
python 03_consultas_mongodb.py
```

## Consultas incluidas (idénticas en los 3 motores)

1. Conteo general de registros por tabla/colección.
2. Top 10 clientes activos con KYC verificado ordenados por ingreso anual.
3. Top 10 cuentas bancarias activas en USD con mayor saldo (con validaciones `assert`).
4. Resumen de transacciones completadas agrupadas por tipo (`tx_type`).
5. Compras con tarjeta completadas agrupadas por categoría (`category`).
6. Últimas 10 transacciones pendientes o fallidas (`pending` / `failed`).
