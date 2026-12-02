
-- PostgreSQL extensions required by PMS.

create schema if not exists extensions;

create extension if not exists pgcrypto
with schema extensions;
