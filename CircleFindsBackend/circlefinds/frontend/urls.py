from django.urls import path
from . import views

urlpatterns = [
    path('', views.home, name='home'),
    path('app/', views.redirect_to_app, name='redirect_to_app'),
    path('contact/', views.contact, name='contact'),
    path('privacy/', views.privacy, name='privacy'),
    path('contacts-data-use/', views.contactsDataUse, name='contactsDataUse'),
    path('terms/', views.terms, name='terms'),
    path('child-safety-standards/', views.childSafetyStandards, name='childSafetyStandards'),
]
