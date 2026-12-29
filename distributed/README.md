# Distributed Deployment (Separate Physical Servers)

This directory splits the monitoring stack into **three independent Compose stacks** so Apache, MySQL, and Prometheus/Grafana can run on separate physical servers without exposing Apache `mod_status` or MySQL `:3306` across the network.

| Role | Example Private IP | Directory | Services |
| --- | --- | --- | --- |
| **Apache server** | `10.0.1.10` | `distributed/apache-server/` | `apache-exporter` (`:9117`), `node-exporter` (`:9100`) |
| **MySQL server** | `10.0.1.20` | `distributed/mysql-server/` | `mysqld-exporter` (`:9104`), `node-exporter` (`:9100`) |
| **Monitoring server** | `10.0.1.30` | `distributed/monitoring-server/` | `prometheus` (`:9090`), `grafana` (`:3000`), `node-exporter` (`:9100`) |

> **Note:** Replace `10.0.1.10`, `10.0.1.20`, and `10.0.1.30` with your real private LAN/VPN IPs.

---

## 1. Apache Server (`10.0.1.10`)

Keep Apache's `/server-status` restricted to `Require local` (`ExtendedStatus On`).

1. Copy `distributed/apache-server/` (and `distributed/scripts/manage.sh`) to the Apache server.
2. Create and edit `.env`:
   ```bash
   cp distributed/apache-server/.env.example distributed/apache-server/.env
   # Set BIND_IP=10.0.1.10
   ```
3. Allow Prometheus on the monitoring server (`10.0.1.30`) to scrape **only** the exporter ports:
   ```bash
   sudo ufw allow from 10.0.1.30 to 10.0.1.10 port 9117 proto tcp
   sudo ufw allow from 10.0.1.30 to 10.0.1.10 port 9100 proto tcp
   ```
4. Start:
   ```bash
   ./distributed/scripts/manage.sh --role apache start
   ```

---

## 2. MySQL Server (`10.0.1.20`)

Keep MySQL's `bind-address = 127.0.0.1`.

1. Copy `distributed/mysql-server/` (and `distributed/scripts/manage.sh`) to the MySQL server.
2. Create the read-only local exporter user (update the password in `setup-mysql-exporter.sql` first):
   ```bash
   sudo mysql < distributed/mysql-server/setup-mysql-exporter.sql
   ```
3. Create and edit `.env`:
   ```bash
   cp distributed/mysql-server/.env.example distributed/mysql-server/.env
   # Set BIND_IP=10.0.1.20 and MYSQL_EXPORTER_PASSWORD to match setup-mysql-exporter.sql
   ```
4. Allow Prometheus on the monitoring server (`10.0.1.30`) to scrape **only** the exporter ports:
   ```bash
   sudo ufw allow from 10.0.1.30 to 10.0.1.20 port 9104 proto tcp
   sudo ufw allow from 10.0.1.30 to 10.0.1.20 port 9100 proto tcp
   ```
5. Start:
   ```bash
   ./distributed/scripts/manage.sh --role mysql start
   ```

---

## 3. Monitoring Server (`10.0.1.30`)

Prometheus and Grafana run on a dedicated Docker **bridge network** (`monitoring`), and Grafana talks to Prometheus via Docker DNS (`http://prometheus:9090`).

1. Copy `distributed/monitoring-server/` (and `distributed/scripts/manage.sh`) to the Monitoring server.
2. Update target IPs in `distributed/monitoring-server/prometheus/prometheus.yml` (`10.0.1.10`, `10.0.1.20`).
   - To monitor multiple Apache or MySQL servers, simply add more targets under `job_name: apache`, `job_name: mysql`, and `job_name: node`. The dashboard already has multi-select `$apache_instance` and `$mysql_instance` dropdowns.
3. Create and edit `.env`:
   ```bash
   cp distributed/monitoring-server/.env.example distributed/monitoring-server/.env
   # Set a strong GF_ADMIN_PASSWORD, GF_ROOT_URL, and adjust GF_BIND_IP if needed
   ```
4. Start (builds config images and creates persistent volumes `prometheus_data` & `grafana_data`):
   ```bash
   ./distributed/scripts/manage.sh --role monitoring start
   ```
5. Verify targets are `UP`:
   - Prometheus UI (bound to `127.0.0.1:9090` by default; access via SSH tunnel or admin LAN): `http://127.0.0.1:9090/targets`
   - Grafana UI: `http://127.0.0.1:3000` (put behind Nginx/Caddy with HTTPS for external access)

---

## 4. Security Notes

- Never expose ports `9090`, `9100`, `9104`, or `9117` to the public internet.
- If traffic crosses an untrusted network, place the servers on a private VPN (WireGuard/Tailscale) or enable TLS + basic auth on the exporters (`--web.config.file`).
- On standard Ubuntu servers using `apt` Docker Engine (not Snap Docker), the `Dockerfile` approach still works cleanly—and `manage.sh` works with the `default` Docker context.
- If you later edit `prometheus.yml`, `alerts.yml`, or dashboard JSON, re-run `./distributed/scripts/manage.sh --role monitoring start` to rebuild and roll out the updated config image.
- To delete a stack: `./distributed/scripts/manage.sh --role <apache|mysql|monitoring> delete` (add `--volumes` to also remove stored Prometheus/Grafana data).
