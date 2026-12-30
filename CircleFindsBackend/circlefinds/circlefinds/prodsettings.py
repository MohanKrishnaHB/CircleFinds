import os
from .settings import *

DEBUG = os.getenv('DJANGO_DEBUG', 'False') == 'True'

CONNECTION = os.getenv('AZURE_POSTGRESQL_CONNECTIONSTRING')
CONNECTION_STR = {pair.split('=')[0]:pair.split('=')[1] for pair in CONNECTION.split(' ')}

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": CONNECTION_STR["dbname"],
        "HOST": CONNECTION_STR["host"],
        "USER": CONNECTION_STR["user"],
        "PASSWORD": CONNECTION_STR["password"],
    }
}