#!/usr/bin/env bash

echo "Starting NWoTD server for teams"

# When I start the server process nvm hasn't run already so npx is not in the path
# TODO Replace the server with a bash process?
NPX="/home/afabre/.config/nvm/versions/node/v22.14.0/bin/npx"
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"
$NPX http-server "$SCRIPT_DIR" -p 65432 --cors "*" -g
