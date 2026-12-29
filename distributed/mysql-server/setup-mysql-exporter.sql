-- Recommended: run mysqld-exporter on the MySQL server itself so MySQL stays
-- bound to 127.0.0.1:3306.
-- Run as MySQL admin: sudo mysql < setup-mysql-exporter.sql

CREATE USER IF NOT EXISTS 'exporter'@'127.0.0.1'
  IDENTIFIED BY 'CHANGE_ME_STRONG_PASSWORD'
  WITH MAX_USER_CONNECTIONS 3;

GRANT PROCESS, REPLICATION CLIENT, SELECT ON *.* TO 'exporter'@'127.0.0.1';

-- Alternative (only if mysqld-exporter runs on a DIFFERENT server, e.g. 10.0.1.30):
--   1. Set bind-address = 10.0.1.20 in /etc/mysql/mysql.conf.d/mysqld.cnf
--   2. Restart MySQL and allow TCP 3306 ONLY from 10.0.1.30
--   3. Replace the statements above with:
--      CREATE USER IF NOT EXISTS 'exporter'@'10.0.1.30'
--        IDENTIFIED BY 'CHANGE_ME_STRONG_PASSWORD'
--        WITH MAX_USER_CONNECTIONS 3;
--      GRANT PROCESS, REPLICATION CLIENT, SELECT ON *.* TO 'exporter'@'10.0.1.30';

FLUSH PRIVILEGES;
