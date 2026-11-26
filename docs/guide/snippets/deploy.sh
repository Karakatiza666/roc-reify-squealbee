#!/usr/bin/env bash
# The deploy step of a basic-webserver app on SQLite. The basic-cli tool
# applies the migrations on one connection (a rebuild needs foreign keys off,
# which a pool cannot promise); then the server starts and only reads the
# schema (`verify!`).
set -euo pipefail
roc build tools/migrate.roc --output=bin/migrate
roc build server.roc --output=bin/server
bin/migrate up app.sqlite
exec bin/server
