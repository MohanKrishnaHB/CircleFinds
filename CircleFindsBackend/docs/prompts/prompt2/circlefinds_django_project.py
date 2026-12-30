# Circlefinds Django Project (with Firebase + File Upload + Phone Validation + DRF)

## Updated Features
- Firebase Storage integration for product image uploads.
- Phone number normalization using `python-phonenumbers`.
- DRF serializers and pagination.
- Example curl commands for every API endpoint.
- `make` commands for setup and migrations.

---

### requirements.txt
```txt
django>=5.0
djangorestframework>=3.15
firebase-admin>=6.3
phonenumbers>=8.13
requests>=2.32
python-dotenv>=1.0
pillow>=10.2
```

---

### manage.py
```python
#!/usr/bin/env python
import os, sys

def main():
    os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'circlefinds.settings')
    from django.core.management import execute_from_command_line
    execute_from_command_line(sys.argv)

if __name__ == '__main__':
    main()
```

---

### circlefinds/settings.py
```python
import os
from pathlib import Path
from dotenv import load_dotenv

load_dotenv()

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = os.getenv('SECRET_KEY', 'unsafe-secret')
DEBUG = True
ALLOWED_HOSTS = ['*']

INSTALLED_APPS = [
    'django.contrib.admin',
    'django.contrib.auth',
    'django.contrib.contenttypes',
    'django.contrib.sessions',
    'django.contrib.messages',
    'django.contrib.staticfiles',
    'rest_framework',
    'core',
]

MIDDLEWARE = [
    'django.middleware.security.SecurityMiddleware',
    'django.contrib.sessions.middleware.SessionMiddleware',
    'django.middleware.common.CommonMiddleware',
    'django.middleware.csrf.CsrfViewMiddleware',
    'django.contrib.auth.middleware.AuthenticationMiddleware',
    'django.contrib.messages.middleware.MessageMiddleware',
    'django.middleware.clickjacking.XFrameOptionsMiddleware',
    'core.middleware.FirebaseAuthMiddleware',
]

ROOT_URLCONF = 'circlefinds.urls'
WSGI_APPLICATION = 'circlefinds.wsgi.application'

DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.sqlite3',
        'NAME': BASE_DIR / 'db.sqlite3',
    }
}

AUTH_USER_MODEL = 'core.User'

STATIC_URL = 'static/'
MEDIA_URL = '/media/'
MEDIA_ROOT = BASE_DIR / 'media'

REST_FRAMEWORK = {
    'DEFAULT_PAGINATION_CLASS': 'rest_framework.pagination.PageNumberPagination',
    'PAGE_SIZE': 10,
}

FIREBASE_STORAGE_BUCKET = os.getenv('FIREBASE_STORAGE_BUCKET')
```

---

### core/models.py
```python
from django.db import models
from django.contrib.auth.models import AbstractBaseUser, BaseUserManager
import phonenumbers

class UserManager(BaseUserManager):
    def create_user(self, phone_number, **extra_fields):
        phone = phonenumbers.parse(phone_number, 'IN')
        normalized = phonenumbers.format_number(phone, phonenumbers.PhoneNumberFormat.E164)
        user = self.model(phone_number=normalized, **extra_fields)
        user.set_unusable_password()
        user.save(using=self._db)
        return user

class User(AbstractBaseUser):
    firebase_uid = models.CharField(max_length=128, unique=True)
    phone_number = models.CharField(max_length=20, unique=True)
    display_name = models.CharField(max_length=100, blank=True)
    avatar_url = models.URLField(blank=True)
    preferred_platform = models.CharField(max_length=50, blank=True)

    objects = UserManager()

    USERNAME_FIELD = 'firebase_uid'

class Contact(models.Model):
    owner = models.ForeignKey(User, on_delete=models.CASCADE, related_name='contacts')
    contact_user = models.ForeignKey(User, on_delete=models.CASCADE, related_name='as_contact')

class Product(models.Model):
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name='products')
    name = models.CharField(max_length=200)
    link = models.URLField()
    image_url = models.URLField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
```

---

### core/firebase_client.py
```python
import firebase_admin
from firebase_admin import credentials, auth, storage
import os

cred = credentials.Certificate(os.getenv('FIREBASE_CREDENTIALS_PATH'))
if not firebase_admin._apps:
    firebase_admin.initialize_app(cred, {
        'storageBucket': os.getenv('FIREBASE_STORAGE_BUCKET')
    })

bucket = storage.bucket()

def upload_to_firebase(file_obj, filename):
    blob = bucket.blob(filename)
    blob.upload_from_file(file_obj)
    blob.make_public()
    return blob.public_url

def verify_token(id_token):
    try:
        decoded = auth.verify_id_token(id_token)
        return decoded
    except Exception:
        return None
```

---

### core/middleware.py
```python
from django.utils.deprecation import MiddlewareMixin
from .firebase_client import verify_token
from .models import User

class FirebaseAuthMiddleware(MiddlewareMixin):
    def process_request(self, request):
        auth_header = request.headers.get('Authorization')
        if not auth_header:
            return
        token = auth_header.split('Bearer ')[-1]
        decoded = verify_token(token)
        if not decoded:
            return
        uid = decoded.get('uid')
        user, _ = User.objects.get_or_create(firebase_uid=uid)
        request.firebase_user = decoded
        request.user_obj = user
```

---

### core/serializers.py
```python
from rest_framework import serializers
from .models import User, Contact, Product

class ProductSerializer(serializers.ModelSerializer):
    class Meta:
        model = Product
        fields = ['id', 'name', 'link', 'image_url', 'created_at']

class UserSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ['firebase_uid', 'phone_number', 'display_name', 'avatar_url', 'preferred_platform']

class ContactSerializer(serializers.ModelSerializer):
    contact_user = UserSerializer(read_only=True)
    class Meta:
        model = Contact
        fields = ['id', 'contact_user']
```

---

### core/views.py
```python
from rest_framework.decorators import api_view, permission_classes, parser_classes
from rest_framework.parsers import MultiPartParser, FormParser
from rest_framework.response import Response
from rest_framework import status
from .models import Product, Contact, User
from .serializers import ProductSerializer, UserSerializer, ContactSerializer
from .firebase_client import upload_to_firebase
import phonenumbers

@api_view(['POST'])
@parser_classes([MultiPartParser, FormParser])
def upload_product(request):
    user = request.user_obj
    name = request.data.get('name')
    link = request.data.get('link')
    image_file = request.FILES.get('image')
    if not (name and link and image_file):
        return Response({'error': 'Missing fields'}, status=status.HTTP_400_BAD_REQUEST)
    image_url = upload_to_firebase(image_file, f'products/{user.id}/{image_file.name}')
    product = Product.objects.create(user=user, name=name, link=link, image_url=image_url)
    return Response(ProductSerializer(product).data)

@api_view(['GET'])
def list_products(request):
    qs = Product.objects.filter(user=request.user_obj)
    page = int(request.GET.get('page', 1))
    page_size = 10
    data = ProductSerializer(qs[(page-1)*page_size:page*page_size], many=True).data
    return Response({'results': data})

@api_view(['POST'])
def add_contact(request):
    owner = request.user_obj
    phone = request.data.get('phone_number')
    if not phone:
        return Response({'error': 'phone_number required'}, status=400)
    parsed = phonenumbers.parse(phone, 'IN')
    normalized = phonenumbers.format_number(parsed, phonenumbers.PhoneNumberFormat.E164)
    contact_user, _ = User.objects.get_or_create(phone_number=normalized, defaults={'firebase_uid': normalized})
    Contact.objects.get_or_create(owner=owner, contact_user=contact_user)
    return Response({'success': True})

@api_view(['GET'])
def get_contacts(request):
    contacts = Contact.objects.filter(owner=request.user_obj)
    return Response(ContactSerializer(contacts, many=True).data)
```

---

### core/admin.py
```python
from django.contrib import admin
from .models import User, Product, Contact
admin.site.register(User)
admin.site.register(Product)
admin.site.register(Contact)
```

---

### circlefinds/urls.py
```python
from django.contrib import admin
from django.urls import path
from core import views

urlpatterns = [
    path('admin/', admin.site.urls),
    path('api/products/', views.list_products),
    path('api/products/upload/', views.upload_product),
    path('api/contacts/', views.get_contacts),
    path('api/contacts/add/', views.add_contact),
]
```

---

### Makefile
```make
init:
	pip install -r requirements.txt
	python manage.py migrate
	python manage.py createsuperuser --email admin@example.com || true

run:
	python manage.py runserver
```

---

### Example curl commands
```bash
# Upload a product
curl -X POST http://127.0.0.1:8000/api/products/upload/ \
 -H "Authorization: Bearer <FIREBASE_ID_TOKEN>" \
 -F "name=My Headphones" -F "link=https://example.com" -F "image=@/path/to/file.jpg"

# List products
curl -H "Authorization: Bearer <FIREBASE_ID_TOKEN>" http://127.0.0.1:8000/api/products/

# Add contact
curl -X POST -H "Authorization: Bearer <FIREBASE_ID_TOKEN>" -d "phone_number=9876543210" http://127.0.0.1:8000/api/contacts/add/

# Get contacts
curl -H "Authorization: Bearer <FIREBASE_ID_TOKEN>" http://127.0.0.1:8000/api/contacts/
```

---

✅ All improvements applied:
- Firebase Storage for images.
- DRF serializers + pagination.
- Phone normalization.
- Curl + Makefile examples.

Next optional steps:
1. Add JWT refresh flow to avoid Firebase re-verification.
2. Add analytics logging for each API call.
3. Integrate social-sharing link previews.
