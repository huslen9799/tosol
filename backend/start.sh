#!/usr/bin/env bash
set -euo pipefail
python manage.py migrate --noinput
python manage.py seed_complexes
exec gunicorn config.wsgi:application --bind "0.0.0.0:${PORT:-8000}" --workers 2 --threads 2 --timeout 60 --access-logfile - --error-logfile -
