#!/bin/bash
# Runs once, when the PostgreSQL volume is empty (docker-entrypoint-initdb.d).
# Creates the app database with an owner role (migrations) and a data-only API role,
# and a separate database for Supabase Auth (GoTrue). Passwords come from deploy/.env.
set -euo pipefail

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
  -v owner_password="$MASTERAPP_OWNER_PASSWORD" \
  -v api_password="$MASTERAPP_API_PASSWORD" \
  -v auth_password="$AUTH_DB_PASSWORD" <<'SQL'
CREATE ROLE masterapp_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'owner_password';
CREATE ROLE masterapp_api LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'api_password';
CREATE DATABASE masterapp OWNER masterapp_owner;
REVOKE ALL ON DATABASE masterapp FROM PUBLIC;
GRANT CONNECT ON DATABASE masterapp TO masterapp_api;

CREATE ROLE supabase_auth_admin LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'auth_password';
CREATE DATABASE auth OWNER supabase_auth_admin;
REVOKE ALL ON DATABASE auth FROM PUBLIC;
SQL

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname auth <<'SQL'
CREATE SCHEMA auth AUTHORIZATION supabase_auth_admin;
ALTER ROLE supabase_auth_admin SET search_path = auth;
SQL

# The API role may use tables only after the migrations grant it (scripts/migrate.mjs).
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname masterapp <<'SQL'
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
SQL
