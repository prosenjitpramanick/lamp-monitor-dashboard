# How the Apache & MySQL Grafana Monitoring Stack Works

This guide explains how every piece of this monitoring stack fits together, how metrics flow from your local **Apache** and **MySQL** servers into **Grafana**, why the Docker setup is structured the way it is, and how to operate or customize it.

---

## 1. High-Level Architecture

The stack uses the standard **pull-based Prometheus + Grafana** architecture inside Docker containers running on the **native host network** (`network_mode: host`, Docker context `default`), bound strictly to `127.0.0.1`:

```mermaid
flowchart LR
    subgraph Host["Local Ubuntu Host (127.0.0.1)"]
        Apache["Apache HTTP Server<br/>:80/server-status?auto"]
        MySQL["MySQL 8.4<br/>:3306"]
    end

    subgraph Docker["Docker Containers (context: default, network_mode: host)"]
        AE["apache-exporter<br/>127.0.0.1:9117/metrics"]
        ME["mysqld-exporter<br/>127.0.0.1:9104/metrics"]
        Prom["Prometheus<br/>127.0.0.1:9090<br/>(15d TSDB + Alerts)"]
        Graf["Grafana<br/>127.0.0.1:3000<br/>(Provisioned Dashboard)"]
    end

    Browser["You (Browser)"]

    AE -- "HTTP GET every 15s" --> Apache
    ME -- "SQL queries every 15s" --> MySQL
    Prom -- "Scrape /metrics" --> AE
    Prom -- "Scrape /metrics" --> ME
    Graf -- "PromQL queries" --> Prom
    Browser -- "View UI" --> Graf
    Browser -. "Inspect targets & alerts" .-> Prom
```

### Key Design Goal
Because all four containers run on the host's loopback (`127.0.0.1`) via the native `default` Docker context:
- **Apache** keeps its `Require local` rule on `/server-status` — no LAN exposure.
- **MySQL** keeps `bind-address = 127.0.0.1` — no LAN exposure.
- **Grafana, Prometheus, and both exporters** bind only to `127.0.0.1`, so nothing is accessible from outside your machine.

---

## 2. End-to-End Metric Flow

1. **Apache (`mod_status`) → `apache-exporter`**
   - Local Apache serves machine-readable stats at `http://127.0.0.1/server-status?auto` (with `ExtendedStatus On`).
   - `apache-exporter` (`lusotycoon/apache-exporter:latest`) parses that output on demand and exposes Prometheus metrics at `http://127.0.0.1:9117/metrics` (e.g., `apache_up`, `apache_accesses_total`, `apache_sent_kilobytes_total`, `apache_duration_ms_total`, `apache_workers`, `apache_scoreboard`, `apache_cpuload`).

2. **MySQL 8.4 → `mysqld-exporter`**
   - `mysqld-exporter` (`prom/mysqld-exporter:latest`) connects to `127.0.0.1:3306` using the read-only `'exporter'@'127.0.0.1'` account (created by `scripts/setup-mysql-exporter.sql` with `MAX_USER_CONNECTIONS 3` and minimal `PROCESS`, `REPLICATION CLIENT`, `SELECT` privileges).
   - It reads `SHOW GLOBAL STATUS`, `SHOW GLOBAL VARIABLES`, and InnoDB stats, and exposes Prometheus metrics at `http://127.0.0.1:9104/metrics` (e.g., `mysql_up`, `mysql_global_status_queries`, `mysql_global_status_commands_total`, `mysql_global_status_threads_connected`, `mysql_global_status_buffer_pool_pages`, `mysql_global_status_innodb_row_ops_total`).

3. **Exporters → Prometheus**
   - Every `15s` (`scrape_interval` in `prometheus/prometheus.yml`), Prometheus scrapes:
     - `127.0.0.1:9090` (self-monitoring)
     - `127.0.0.1:9117` (`apache`)
     - `127.0.0.1:9104` (`mysql`)
   - Metrics are stored in the persistent named volume `prometheus_data` with `15d` retention.
   - Every `15s` (`evaluation_interval`), Prometheus also evaluates the 6 alert rules in `prometheus/alerts.yml`.

4. **Prometheus → Grafana**
   - Grafana auto-provisions the Prometheus datasource (`http://127.0.0.1:9090`) and the **Apache & MySQL Performance** dashboard (`apache-mysql-perf`) on startup.
   - The dashboard is configured as Grafana's default home page (`GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH`), auto-refreshes every `10s`, and runs PromQL queries against Prometheus (storing UI state/users in the persistent named volume `grafana_data`).

---

## 3. Why Config Files Are Built Into Local Images

This machine has **two** Docker engines:
- `desktop-linux` (**Docker Desktop** inside a LinuxKit VM): does not share `/var/www/html/...` by default, and its `network_mode: host` refers to the VM's loopback rather than the Ubuntu host's loopback.
- `default` (**Snap Docker** on the real Ubuntu kernel): `network_mode: host` reaches local Apache and MySQL directly, but Snap confinement restricts bind mounts outside `$HOME`.

To solve both cleanly without moving the project or relaxing security:
- `prometheus/Dockerfile` copies `prometheus.yml` and `alerts.yml` into `local/apache-mysql-prometheus:latest`.
- `grafana/Dockerfile` copies `provisioning/` into `local/apache-mysql-grafana:latest`.
- `docker compose build` sends those files as a tar stream over the Docker socket, so **no `/var/www/html` bind mounts are needed**.
- **No secrets are baked into any image:** MySQL credentials are passed strictly at container runtime via `MYSQLD_EXPORTER_PASSWORD` + `--mysqld.username`, and Grafana admin credentials are passed via environment variables from `.env`.
- Persistent data (`prometheus_data`, `grafana_data`) lives in Docker **named volumes**, so rebuilding config images preserves historical metrics.

---

## 4. How `scripts/manage.sh` Works

[manage.sh](scripts/manage.sh) wraps `docker compose` safely so you don't have to remember flags, contexts, or environment variables:

1. **Docker context selection**: Defaults to `DOCKER_CONTEXT=default` (can be overridden in `.env` or your shell environment) so it always talks to native host Docker rather than Docker Desktop.
2. **Safe `.env` reading**: Reads `DOCKER_CONTEXT`, `MYSQL_EXPORTER_USER`, and `MYSQL_EXPORTER_PASSWORD` with Python instead of `source .env`, avoiding accidental shell execution or quoting bugs.
3. **Automatic `.my.cnf` fallback**: If `MYSQL_EXPORTER_PASSWORD` isn't set in `.env` or the shell, it parses `[client]` `user` and `password` from `mysql-exporter/.my.cnf` into memory (never printing them or writing them into an image).
4. **Commands**:
   - `./scripts/manage.sh start` — Loads credentials, rebuilds local config images if changed (`up -d --build`), starts all 4 containers, and prints access URLs.
   - `./scripts/manage.sh stop` — Stops containers without deleting containers or data volumes.
   - `./scripts/manage.sh restart` — Restarts all containers.
   - `./scripts/manage.sh status` — Runs `docker compose ps`.
   - `./scripts/manage.sh logs [service]` — Follows logs for all services or one service (e.g., `grafana`, `prometheus`, `apache-exporter`, `mysqld-exporter`).
   - `./scripts/manage.sh delete` — Prompts for confirmation and removes containers/networks while keeping data volumes (`prometheus_data`, `grafana_data`).
   - `./scripts/manage.sh delete --volumes` (`-v`) — Also deletes the stored Prometheus and Grafana data volumes. Add `-y` / `--yes` to skip confirmation.

---

## 5. File Map

| Path | Purpose |
| --- | --- |
| `docker-compose.yml` | Defines the 4 services, host networking, healthchecks, and named volumes |
| `.env.example` / `.env` | Grafana credentials, ports, scrape target URIs, retention (`.env` is gitignored) |
| `mysql-exporter/.my.cnf.example` / `.my.cnf` | MySQL exporter credentials read at runtime by `manage.sh` (`.my.cnf` is gitignored) |
| `prometheus/Dockerfile` | Packages `prometheus.yml` and `alerts.yml` into `local/apache-mysql-prometheus:latest` |
| `prometheus/prometheus.yml` | Global scrape interval (`15s`), alert rule file path, and scrape targets |
| `prometheus/alerts.yml` | 6 alert rules for Apache and MySQL health/saturation |
| `grafana/Dockerfile` | Packages `grafana/provisioning/` into `local/apache-mysql-grafana:latest` |
| `grafana/provisioning/datasources/prometheus.yml` | Auto-configures Prometheus (`uid: prometheus`) as the default datasource |
| `grafana/provisioning/dashboards/dashboards.yml` | Tells Grafana to load dashboards into folder **Local Infrastructure** |
| `grafana/provisioning/dashboards/json/apache-mysql-performance.json` | The 25-panel (4 rows, 21 visualizations) Grafana dashboard |
| `scripts/setup-mysql-exporter.sql` | Creates the read-only `'exporter'@'127.0.0.1'` MySQL 8.4 user |
| `scripts/check-local-prereqs.sh` | Pre-flight check for `.my.cnf`, `.env`, Docker, Apache `mod_status`, and MySQL port `3306` |
| `scripts/manage.sh` | Lifecycle helper (`start`, `stop`, `restart`, `status`, `logs`, `delete`) |

---

## 6. What the Dashboard Monitors

1. **Overview & Health**
   - **Apache Status** / **MySQL Status** (`apache_up`, `mysql_up`)
   - **Apache Uptime** / **MySQL Uptime**
   - **Apache Busy Workers %** (`sum by (instance) (apache_workers{state="busy"}) / sum by (instance) (apache_workers)`)
   - **MySQL Connection Usage %** (`threads_connected / max_connections`)
2. **Apache HTTP Server Performance**
   - **Requests / sec**, **Network Traffic Sent**, **Avg Request Duration**
   - **Workers (Busy vs Idle)**, **Scoreboard States** (excludes `open_slot` so active states stay readable), **CPU Load** (`apache_cpuload`)
3. **MySQL Performance & Throughput**
   - **Queries, Questions & Slow Queries / sec**
   - **SQL Commands / sec** (`select`, `insert`, `update`, `delete`, `commit`, `rollback`)
   - **Network I/O** (`bytes_received`, `bytes_sent`)
   - **Connections & Threads** (connected, running, cached vs `max_connections`)
   - **Connection Errors & Turnover** (new connects, aborted connects, aborted clients)
   - **Temp Tables, Full Joins & Table Locks**
4. **MySQL InnoDB Buffer Pool & Row Operations**
   - **InnoDB Buffer Pool Hit Ratio** (target `>= 99%`)
   - **InnoDB Buffer Pool Pages** (`data`, `free`, `misc`, `dirty`, and computed `total`)
   - **InnoDB Row Operations / sec** (`read`, `inserted`, `updated`, `deleted`)

### Configured Prometheus Alert Rules
| Alert | Condition | Duration | Severity |
| --- | --- | --- | --- |
| `ApacheDown` | `apache_up == 0` | `1m` | critical |
| `ApacheHighWorkerUtilization` | Busy workers > 85% | `5m` | warning |
| `MySQLDown` | `mysql_up == 0` | `1m` | critical |
| `MySQLHighConnections` | Connected threads > 80% of `max_connections` | `5m` | warning |
| `MySQLSlowQueriesSpike` | Slow query rate > 1/s | `5m` | warning |
| `MySQLBufferPoolLowHitRatio` | Hit ratio < 95% (while read requests > 10/s) | `10m` | warning |

*(Alerts are evaluated and visible at `http://127.0.0.1:9090/alerts`. To send notifications to Slack/email/etc., add Alertmanager to the stack.)*

---

## 7. Common Operations

- **View the dashboard**: Open `http://127.0.0.1:3000` (log in with `.env` credentials, or `admin` / `admin` if no `.env` is set).
- **Verify scraping is healthy**: Open `http://127.0.0.1:9090/targets` — all three jobs (`apache`, `mysql`, `prometheus`) should show `UP`.
- **Apply edits to dashboard JSON, `prometheus.yml`, or `alerts.yml`**:
  ```bash
  ./scripts/manage.sh start
  ```
  Docker rebuilds only the changed config layer (usually ~2 seconds) and recreates the updated container while keeping stored metrics intact.
- **Check logs for a specific service**:
  ```bash
  ./scripts/manage.sh logs mysqld-exporter
  ```
- **Rotate the MySQL exporter password**:
  1. Update the password in MySQL (`ALTER USER 'exporter'@'127.0.0.1' IDENTIFIED BY 'new_password';`).
  2. Update `mysql-exporter/.my.cnf` (or `MYSQL_EXPORTER_PASSWORD` in `.env`).
  3. Run `./scripts/manage.sh start`.
- **Fresh start (wipe history)**:
  ```bash
  ./scripts/manage.sh delete --volumes
  ./scripts/manage.sh start
  ```
