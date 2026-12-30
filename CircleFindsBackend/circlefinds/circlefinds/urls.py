"""
URL configuration for circlefinds project.

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/5.2/topics/http/urls/
Examples:
Function views
    1. Add an import:  from my_app import views
    2. Add a URL to urlpatterns:  path('', views.home, name='home')
Class-based views
    1. Add an import:  from other_app.views import Home
    2. Add a URL to urlpatterns:  path('', Home.as_view(), name='home')
Including another URLconf
    1. Import the include() function: from django.urls import include, path
    2. Add a URL to urlpatterns:  path('blog/', include('blog.urls'))
"""
from django.contrib import admin
from django.templatetags.static import static
from django.urls import path, include
from django.shortcuts import redirect

from core.views import admin_console_view, customer_retention_dashboard_view

urlpatterns = [
    # Browsers ask for /favicon.ico on their own, whatever the page links.
    # Resolved per request, so startup doesn't need the static manifest.
    path('favicon.ico', lambda request: redirect(static('app/images/favicon.png'))),
    path('', include('frontend.urls')),
    path('admin/console/', admin_console_view, name='admin_console'),
    path('admin/retention/', customer_retention_dashboard_view, name='customer_retention_dashboard'),
    path('admin/', admin.site.urls),
    path('api/', include('core.urls')),
]
