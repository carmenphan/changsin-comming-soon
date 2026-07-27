#!/bin/sh

set -eu

script_path="$(readlink -f "$0")"
script_dir="$(dirname "$script_path")"
project_dir="$(dirname "$script_dir")"

cd "$project_dir"

docker compose \
    -f docker-compose.yml \
    -f docker-compose.prod.yml \
    exec -T nginx nginx -s reload
