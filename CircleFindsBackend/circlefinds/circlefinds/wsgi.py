"""
WSGI config for circlefinds project.

It exposes the WSGI callable as a module-level variable named ``application``.

For more information on this file, see
https://docs.djangoproject.com/en/5.2/howto/deployment/wsgi/
"""

import os

from django.core.wsgi import get_wsgi_application
settings_module = 'circlefinds.prodsettings' if os.getenv('DJANGO_PRODUCTION', 'False') == 'True' else 'circlefinds.settings'
os.environ.setdefault('DJANGO_SETTINGS_MODULE', settings_module)

application = get_wsgi_application()

# Push notification scheduler (core/push.py): a daemon thread per worker;
# a DB lease lets only one of them run each tick.
if os.getenv('PUSH_SCHEDULER_ENABLED', 'True') == 'True':
    from core.push import start_background_ticker
    start_background_ticker()
