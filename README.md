# Apache & MySQL Grafana Monitoring

This repository provides two ready-to-use Docker Compose setups for monitoring **Apache HTTP Server** and **MySQL 8.4** with **Prometheus** and **Grafana**:

| Setup | Folder | Use When |
| --- | --- | --- |
| **Single-server (local)** | [local-server/](local-server/README.md) | Apache, MySQL, Prometheus, and Grafana all run on the same host (`127.0.0.1`) |
| **Distributed (multi-server)** | [distributed/](distributed/README.md) | Apache, MySQL, and Monitoring run on separate physical servers / VMs |

## Quick Commands

### Single-server (`local-server/`)
```bash
./local-server/scripts/manage.sh start
./local-server/scripts/manage.sh status
./local-server/scripts/manage.sh stop
./local-server/scripts/manage.sh delete
```
See [local-server/HowTo.md](local-server/HowTo.md) for a detailed walkthrough.

### Multi-server (`distributed/`)
```bash
./distributed/scripts/manage.sh --role apache start
./distributed/scripts/manage.sh --role mysql start
./distributed/scripts/manage.sh --role monitoring start
```
See [distributed/README.md](distributed/README.md) for full deployment and firewall instructions.
