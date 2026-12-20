CREATE ROLE app_user LOGIN PASSWORD 'app_pass';
GRANT CONNECT ON DATABASE hotels TO app_user;
GRANT USAGE ON SCHEMA public TO app_user;