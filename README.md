# NovaBank USD · Python + PostgreSQL, MySQL y MongoDB

Proyecto práctico basado en el **Nivel 3 · Sesión 4 (UNEWEB)**: consumo y consulta de una base de datos bancaria digital (`NovaBank USD`) desde Python sobre tres gestores locales (**PostgreSQL**, **MySQL** y **MongoDB**), sin Docker.

## Estructura del proyecto

- `novabank_postgres.sql` — Script SQL completo de la base de datos bancaria NovaBank (USD) para PostgreSQL (9 tablas, tipos ENUM, función transaccional, 3 vistas y datos semilla).
- `cargar_bases_de_datos.py` — Script unificado que carga NovaBank en **PostgreSQL**, **MySQL** y **MongoDB** locales (sin Docker).
- `01_consultas_postgres.py` — 6 consultas útiles en **PostgreSQL** (`SQLAlchemy` + `text()` parametrizado + `pandas.read_sql_query()` + validaciones `assert`).
- `02_consultas_mysql.py` — Las mismas 6 consultas en **MySQL** (`SQLAlchemy` + `PyMySQL` + `pandas`).
- `03_consultas_mongodb.py` — Las mismas 6 consultas en **MongoDB** (`pymongo` con `count_documents`, `find` y `aggregate` + `pandas`).
- `requirements.txt` — Dependencias de Python.
- `.env.example` — Plantilla de variables de entorno locales.

> Todos los scripts usan nomenclatura en inglés en el código y comentarios en español línea por línea con fines didácticos.

## Requisitos previos (locales)

- Python 3.10 o superior
- **PostgreSQL** local (instalado y en ejecución; el script `cargar_bases_de_datos.py` crea y carga las tablas automáticamente)
- **MySQL** local
- **MongoDB Community Server** local (`mongod`)

---

## Instalación y configuración

### En Windows (PowerShell / CMD)

1. Verifica que tus servicios locales de **PostgreSQL**, **MySQL** y **MongoDB** estén iniciados (puedes revisarlos en `services.msc` o desde PowerShell como Administrador):
   ```powershell
   Get-Service *postgres*, *mysql*, *mongo*
   ```

2. Crea y activa el entorno virtual:
   ```powershell
   python -m venv .venv
   .\.venv\Scripts\Activate.ps1
   ```
   *(Si usas CMD en lugar de PowerShell, activa con: `.venv\Scripts\activate.bat`)*

3. Instala las dependencias:
   ```powershell
   pip install -r requirements.txt
   ```

4. Crea tu archivo `.env` a partir de la plantilla y edita tus credenciales locales:
   ```powershell
   copy .env.example .env
   ```

---

### En Linux (Ubuntu / Debian)

1. Verifica que tus servicios locales estén activos:
   ```bash
   sudo systemctl status postgresql mysql mongod
   ```
   *(Si alguno está detenido, inícialo con `sudo systemctl start postgresql mysql mongod`)*

2. Crea y activa el entorno virtual:
   ```bash
   python3 -m venv .venv
   source .venv/bin/activate
   ```
   *(Si falta el módulo `venv` en Ubuntu/Debian, instálalo con: `sudo apt install python3-venv`)*

3. Instala las dependencias:
   ```bash
   pip install -r requirements.txt
   ```

4. Crea tu archivo `.env` a partir de la plantilla y edita tus credenciales locales:
   ```bash
   cp .env.example .env
   ```

---

## Configuración del archivo `.env`

Ajusta los valores en `.env` según tu usuario y contraseña locales:

```env
POSTGRES_URL=postgresql+psycopg2://postgres:tu_password@localhost:5432/postgres
MYSQL_URL=mysql+pymysql://root:tu_password@localhost:3306/novabank
MONGO_URI=mongodb://localhost:27017/
MONGO_DB=novabank
```

## Carga de datos en PostgreSQL, MySQL y MongoDB

Con el entorno virtual activado y los 3 servicios locales corriendo, ejecuta un solo comando para cargar todo:

```bash
python cargar_bases_de_datos.py
```

También puedes cargar un solo gestor si lo necesitas:

```bash
python cargar_bases_de_datos.py --solo postgres
python cargar_bases_de_datos.py --solo mysql
python cargar_bases_de_datos.py --solo mongodb
```

## Ejecución de los scripts de consulta

Con el entorno virtual activado (funciona igual en Windows y Linux):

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
