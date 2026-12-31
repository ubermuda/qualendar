#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker build -q -t qualendar:tb .
id=$(docker run --rm -d --network none -e QUALENDAR_PASSWORD=disposable-test-only "${IMAGE:-qualendar:household}")
trap 'docker stop -t 1 "$id" >/dev/null' EXIT
docker run --rm --network "container:$id" qualendar:tb
