-- Run as MySQL root/admin on the local MySQL 8.4 instance:
--   sudo mysql < scripts/setup-mysql-exporter.sql
-- Replace CHANGE_ME_STRONG_PASSWORD with the exact password in mysql-exporter/.my.cnf.

CREATE USER IF NOT EXISTS 'exporter'@'127.0.0.1'
  IDENTIFIED BY 'CHANGE_ME_STRONG_PASSWORD'
  WITH MAX_USER_CONNECTIONS 3;

-- Minimal read-only privileges for mysqld_exporter on MySQL 8.4
GRANT PROCESS, REPLICATION CLIENT, SELECT ON *.* TO 'exporter'@'127.0.0.1';

FLUSH PRIVILEGES;
