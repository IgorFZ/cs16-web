#!/bin/bash
# Stop the CS 1.6 web server
cd "$(dirname "$0")"
docker compose --profile caddy down
echo "Server stopped."
