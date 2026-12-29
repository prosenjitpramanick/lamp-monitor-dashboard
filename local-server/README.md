# Apache & MySQL Grafana Monitoring Stack

A Docker Compose monitoring stack (**Grafana + Prometheus + `apache_exporter` + `mysqld_exporter`**) pre-configured to monitor **local host** Apache HTTP Server and MySQL 8.4 performance with a provisioned Grafana dashboard and Prometheus alert rules.

> Deploying Apache, MySQL, and Monitoring on **separate physical servers**? See [distributed/README.md](../distributed/README.md).

## Architecture

All four containers run with `network_mode: host` and bind strictly to `127.0.0.1`:

| Service | Address | Purpose |
| --- | --- | --- |
| **Grafana** | `http://127.0.0.1:3000` | Provisioned **Apache & MySQL Performance** dashboard |
| **Prometheus** | `http://127.0.0.1:9090` | Metrics storage (`15d` retention) and alert evaluation |
| **`apache_exporter`** | `http://127.0.0.1:9117/metrics` | Scrapes local `http://127.0.0.1/server-status?auto` |
| **`mysqld_exporter`** | `http://127.0.0.1:9104/metrics` | Scrapes local MySQL at `127.0.0.1:3306` |

Because the exporters use the native host loopback interface (Docker context `default`), your existing Apache `Require local` rule and MySQL `bind-address = 127.0.0.1` remain intact and nothing is exposed to the LAN. Non-secret config files (`prometheus/` and `grafana/provisioning/`) are built into tiny local images so Snap Docker works cleanly even outside `$HOME`; MySQL credentials are passed at runtime via `MYSQLD_EXPORTER_PASSWORD` (never baked into images).

## What's Included

- `docker-compose.yml` — Full 4-service stack with healthchecks and persistent volumes (no host bind mounts required)
- `prometheus/Dockerfile`, `prometheus/prometheus.yml`, `prometheus/alerts.yml` — 15s scrape jobs for Prometheus, Apache, and MySQL plus 6 alert rules
- `grafana/Dockerfile`, `grafana/provisioning/` — Auto-provisioned Prometheus datasource and **Apache & MySQL Performance** dashboard (21 panels across 4 rows, set as Grafana home dashboard):
  1. **Overview & Health**: Apache/MySQL UP/DOWN status, uptimes, busy worker %, connection usage %
  2. **Apache HTTP Server Performance**: requests/s, traffic sent, avg request duration, busy vs idle workers, scoreboard states, CPU load
  3. **MySQL Performance & Throughput**: queries/questions/slow queries/s, SQL commands/s, network I/O, connections & threads, aborted connects/clients, temp tables/full joins/table locks
  4. **MySQL InnoDB Buffer Pool & Row Operations**: buffer pool hit ratio, buffer pool pages (data/free/misc/old/dirty/total), InnoDB row ops/s
- `scripts/setup-mysql-exporter.sql` — Creates the read-only `'exporter'@'127.0.0.1'` MySQL user
- `scripts/check-local-prereqs.sh` — Pre-flight check script before starting the stack
- `scripts/manage.sh` — Helper script to `start`, `stop`, `restart`, `status`, `logs`, or `delete` the containers

## Local Host Notes

Detected on this machine:
- **Apache 2.4.66** on port `80` with `mod_status` already enabled (`ExtendedStatus On`, `Require local`).
- **MySQL 8.4.13** bound to `127.0.0.1:3306`.

## Quick Start

### 1. Configure secrets

```bash
cp .env.example .env
cp mysql-exporter/.my.cnf.example mysql-exporter/.my.cnf
```

Edit `.env` to set a strong `GF_ADMIN_PASSWORD`, and edit `mysql-exporter/.my.cnf` to set a strong password for the `exporter` MySQL user.

### 2. Create the MySQL exporter user

Update the password in `scripts/setup-mysql-exporter.sql` to match `mysql-exporter/.my.cnf`, then run:

```bash
sudo mysql < scripts/setup-mysql-exporter.sql
```

### 3. Run prerequisite checks

```bash
./scripts/check-local-prereqs.sh
```

> Make sure your local `apache2` and `mysql` services are running (`sudo systemctl start apache2 mysql` if needed).

### 4. Start / Stop / Delete the Docker stack

Using the helper script:

```bash
./scripts/manage.sh start            # Start all containers
./scripts/manage.sh status           # Show container status
./scripts/manage.sh logs             # Follow logs (or add a service name, e.g. grafana)
./scripts/manage.sh stop             # Stop containers (keep containers & data)
./scripts/manage.sh restart          # Restart containers
./scripts/manage.sh delete           # Stop & remove containers (keep data volumes)
./scripts/manage.sh delete --volumes # Also delete Prometheus & Grafana data volumes
```

Or directly with Docker Compose:

```bash
docker compose up -d
docker compose ps
docker compose logs -f apache-exporter mysqld-exporter
```

### 5. Open Grafana

- **Grafana**: http://127.0.0.1:3000 (credentials from `.env`, default `admin` / `admin`)
  - The **Apache & MySQL Performance** dashboard opens as the home dashboard (also in folder **Local Infrastructure**).
- **Prometheus targets**: http://127.0.0.1:9090/targets (verify `apache`, `mysql`, and `prometheus` are all `UP`).
- **Prometheus alerts**: http://127.0.0.1:9090/alerts

## Troubleshooting

- **MySQL exporter fails to connect**: Confirm MySQL is listening on `127.0.0.1:3306`, the password in `mysql-exporter/.my.cnf` matches the `'exporter'@'127.0.0.1'` user, and `mysql-exporter/.my.cnf` is a *file* (not a directory created by Docker when missing).
- **Apache exporter shows `apache_up == 0`**: Test `curl -s http://127.0.0.1/server-status?auto`. Confirm `mod_status` is enabled and `Apache` is listening on port `80`.
- **No slow queries shown**: Slow query logging is disabled by default in `/etc/mysql/mysql.conf.d/mysqld.cnf`, though the `Slow_queries` counter is still tracked based on `long_query_time` (default 10s). To catch slower dev queries earlier, set `long_query_time = 2` (or lower) in MySQL.
- **Changing config or dashboard JSON**: Re-run `./scripts/manage.sh start` so the local `prometheus` / `grafana` config images rebuild automatically.
- **MySQL exporter credentials**: `scripts/manage.sh` reads `MYSQL_EXPORTER_PASSWORD` from `.env`, or automatically falls back to `mysql-exporter/.my.cnf` at runtime (without printing or baking credentials into images).
- **Stopping the stack**:
  ```bash
  docker compose down
  # Add -v to also delete stored Prometheus and Grafana data volumes
  ```
