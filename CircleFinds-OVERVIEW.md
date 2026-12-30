# CircleFinds — Project Overview

CircleFinds is a **contact-based product recommendation app**. Users sign in with phone OTP, share product reviews/links with their contact circle, and see products shared by people in their network — not a public marketplace.

This document covers both repositories in the Mohan Projects workspace:

| Folder | Purpose |
|--------|---------|
| `CircleFinds-App/` | Flutter app for Android and iOS |
| `CircleFindsBackend/` | Django backend APIs + company website pages |

---

## CircleFinds-App (Flutter)

**Branch:** `features/v2` · **Version:** 2.0.0+10 · **Package:** `circle_finds_v2`

### Stack

- Hand-written Flutter (v2 rewrite, not FlutterFlow)
- **State management:** Provider + `SessionController`
- **UI:** Material 3, warm yellow brand (`#F4B400`), cream background (`#FFFBF2`)
- **Auth:** Firebase phone OTP → Bearer token on all API calls
- **API base URL:** `https://circlefinds.com/api`
- **Website URL:** `https://circlefinds.com`

### Project Structure (`lib/`)

```
lib/
├── main.dart                          # Entry: Firebase init → runApp
├── firebase_options.dart              # FlutterFire Android/iOS config
├── app/
│   ├── app.dart                       # MaterialApp + auth gate
│   └── theme/app_theme.dart           # Brand colors, Google Fonts (Inter)
├── core/
│   ├── config/app_config.dart         # baseUrl, website, Firebase options
│   ├── models/
│   │   ├── contact_entry.dart
│   │   ├── product_item.dart
│   │   └── user_profile.dart
│   ├── services/
│   │   ├── api_service.dart           # All REST calls
│   │   ├── auth_service.dart          # Firebase phone OTP
│   │   └── contact_service.dart       # Read/hash/normalize contacts
│   └── state/
│       └── session_controller.dart    # Global app state (Provider)
├── features/
│   ├── auth/                          # Intro, login, OTP, register
│   ├── home/                          # App shell + product feed
│   ├── search/                        # Product search
│   ├── products/                      # Add, edit, detail, my products
│   └── profile/                       # Profile, privacy, contacts settings
└── shared/
    ├── utils/contacts_permission_helper.dart
    └── widgets/
        ├── contacts_permission_banner.dart
        └── product_card.dart
```

### App Initialization Flow

```mermaid
flowchart TD
    A[main.dart] --> B[WidgetsFlutterBinding]
    B --> C[Firebase.initializeApp]
    C --> D[CircleFindsApp]
    D --> E[ChangeNotifierProvider SessionController]
    E --> F[session.initialize]
    F --> G{isInitializing?}
    G -->|yes| H[LoadingScreen]
    G -->|no| I{authenticated?}
    I -->|no| J[IntroConsentPage]
    I -->|yes| K{needsRegistration?}
    K -->|yes| L[RegisterPage]
    K -->|no| M[AppShell]
```

**`SessionController.initialize()`:**

1. `AuthService.initializeFirebase()` → phone auth settings (iOS reCAPTCHA).
2. Read Firebase ID token → `_token`.
3. If token exists → `GET /self/` → set `_user` or `_needsRegistration`.
4. Set `_isInitializing = false` and `notifyListeners()`.

**Post-login paths:**

- Existing user → `AppShell`
- New Firebase user, no backend profile → `RegisterPage`
- Logged out → `IntroConsentPage` → `LoginPage` → `VerifyOtpPage` → `AppShell` or `RegisterPage`

### Main Features

| Module | Role |
|--------|------|
| **Auth** | 3-step intro + consent; phone OTP (Firebase); country picker; registration with profile photo, DOB, gender, privacy mode |
| **Home** | Paginated feed (`/feed/`); pull-to-refresh; contacts sync on first entry; permission banner |
| **Search** | Query products via `/search/?q=` |
| **Products** | Add (link + OG metadata, rating, review, description, photo); edit/delete; my products list; detail with owner actions |
| **Profile** | User card; My Products, Add Product, Update Profile, Privacy, Logout, Delete Account |
| **Contacts / privacy** | Read device contacts → MD5 hash of E.164 numbers → sync to `/contacts/`; visibility modes; per-contact `shareAllowed`; exclusion UI |

### Navigation

- **No** `go_router` or named routes — imperative `Navigator.push` / `pushAndRemoveUntil`
- **Root gate** in `CircleFindsApp._buildHome()` only
- **Main shell:** `AppShell` with 4 bottom tabs: Home, Search, Add Product, Profile

### API Endpoints (Flutter → Backend)

| Method | Path | Purpose |
|--------|------|---------|
| GET | `/self/` | Current user profile |
| PUT | `/self/` | Update profile (multipart) |
| DELETE | `/self/` or `/user/delete/` | Delete account |
| POST | `/user/register/` | New user registration |
| GET/POST | `/contacts/` | List/sync contacts (`operation: sync`) |
| GET | `/feed/` | Home feed (`page_number`, `page_size`) |
| GET | `/search/` | Search (`q`, pagination) |
| GET/POST/PUT/DELETE | `/products/`, `/products/:id/` | CRUD products |
| POST | `/helper/og-metadata/` | Fetch title/image from product URL |

**Auth:** `Authorization: Bearer <firebase_id_token>` on every API call.

### Key Dependencies

| Package | Use |
|---------|-----|
| `provider` | Global session state |
| `http` | REST client |
| `firebase_core`, `firebase_auth` | Init + phone OTP |
| `google_fonts`, `flutter_svg` | Typography + logo |
| `cached_network_image` | Product images |
| `shared_preferences` | Intro consent, banner dismissal |
| `permission_handler` | Notifications, app settings |
| `flutter_contacts` | Read contacts + permission API |
| `image_picker` | Profile/product photos |
| `phone_numbers_parser`, `crypto` | E.164 validation + MD5 hashing |
| `url_launcher` | Privacy/terms links, product URLs |

**SDK:** Dart `^3.10.4`

### Recent Work (`features/v2`)

- Contacts permission enhancements (banner, info page, helpers)
- Product **description** field
- Android + iOS platform polish
- Intro page and branding updates
- v2 rewrite from FlutterFlow-generated code

---

## CircleFindsBackend (Django)

**Branch:** `features/opengraph-integration` (mostly merged to `main`)

### Stack

- Django 5.2, function-based API views
- **Database:** SQLite (dev) / PostgreSQL on Azure (prod)
- **Auth:** Firebase ID token verification via `firebase_admin`
- **Storage:** Azure Blob for profile/product photos
- **Integrations:** Open Graph.io for product link metadata

### Project Structure

```
CircleFindsBackend/
├── .github/workflows/          # Azure deploy (main → prod, dev → dev)
├── circlefinds/                # Django project root
│   ├── manage.py
│   ├── requirements.txt
│   ├── circlefinds/            # settings, urls, wsgi
│   ├── core/                   # models, API, business logic
│   ├── frontend/               # marketing/legal pages (no models)
│   ├── templates/
│   ├── static/
│   └── secrets/                # Firebase service account JSON
└── venv/
```

| App | Role |
|-----|------|
| **`core`** | Users, contacts, products, REST API, sharing logic, OG integration |
| **`frontend`** | Template views for website pages (routed via root `urls.py`) |

**Run locally:** `cd circlefinds && python manage.py runserver`  
**Settings switch:** `DJANGO_PRODUCTION=True` → `prodsettings` (Postgres); otherwise SQLite.

### Data Models

All models in `circlefinds/core/models.py`.

#### User
- **Identity:** `user_id` (Firebase UID), `phone_number_hash` (MD5 of phone)
- **Profile:** `user_name`, names, gender, DOB, `profile_photo`, `visibility_preference`
- **Visibility choices:** `my_contacts` | `except_contacts` | `everyone`

#### Contact
- **`owner`** → `User`
- **`phone_number_hash`** — hashed contact phone (no plaintext in DB)
- **`reference_user`** → `User` (nullable) — linked CircleFinds user if registered
- **`products_share_allowed`** — per-contact share flag
- **Unique:** `(owner, phone_number_hash)`

#### Product
- **`owner`** → `User`
- Fields: title, description, link, photo, rating, review, timestamps
- **`shared_with`** → M2M `User` — cache of who can see this product

```mermaid
erDiagram
    User ||--o{ Contact : owns
    User ||--o{ Product : owns
    User ||--o{ Contact : "referenced as reference_user"
    Product }o--o{ User : shared_with
    Contact }o--o| User : reference_user
```

### Sharing Model

- **Outbound:** When contacts/products change, `refresh_product_shares_for_owner()` updates `Product.shared_with` based on owner visibility + contact flags.
- **Inbound:** Feed/search use `get_viewable_products_queryset(viewer)` — products from allowed contacts where `shared_with` includes the viewer.
- Phone numbers stored as MD5 hashes; Firebase holds real phone auth.

### API Routes (`/api/`)

| Method(s) | Path | Auth | Purpose |
|-----------|------|------|---------|
| POST | `user/register/` | Firebase | Create profile after Firebase sign-in |
| DELETE | `user/delete/` | Firebase + DB user | Delete account + assets |
| GET/PUT/DELETE | `self/` | Firebase + DB user | Profile CRUD |
| GET/POST | `contacts/` | Firebase + DB user | List or bulk upsert contacts |
| GET/DELETE | `contacts/<id>/` | Firebase + DB user | Single contact |
| GET/POST | `products/` | Firebase + DB user | List/create products |
| GET/PUT/DELETE | `products/<id>/` | Firebase + DB user | Get, update, delete |
| GET | `search/?q=&page_number=&page_size=` | Firebase + DB user | Search viewable products |
| GET | `feed/?page_number=&page_size=` | Firebase + DB user | Paginated feed |
| GET/POST | `authenticate/` | Firebase | Echo decoded token info |
| POST | `helper/og-metadata/` | Firebase | Fetch OG title/image/description for a URL |
| GET/POST | `helper/repair-product-shares/` | **None** | Rebuild all `shared_with` |
| GET/POST | `helper/backfill-product-descriptions/` | **None** | OG backfill descriptions |
| GET/POST | `helper/backfill-product-images/` | **None** | OG backfill images |

### Authentication

1. Mobile client completes phone auth with Firebase SDK.
2. Client sends `Authorization: Bearer <firebase_id_token>` on API calls.
3. `firebase_auth_required` / `firebase_user_required` decorators verify via `firebase_admin.auth.verify_id_token()`.
4. `firebase_user_required` loads `core.User` by Firebase UID.

Legacy JWT/OTP paths exist in code but are not the primary production flow.

### Website Pages

| URL | Template |
|-----|----------|
| `/` | `index.html` |
| `/privacy/` | `privacy.html` |
| `/terms/` | `terms.html` |
| `/child-safety-standards/` | `child-safety-standards.html` |
| `/contacts-data-use/` | `contacts-data-use.html` |

### Key Integrations

| Integration | Usage |
|-------------|---------|
| **Firebase Admin** | Verify ID tokens |
| **Azure Blob Storage** | Profile and product photos |
| **Open Graph.io** | OG title, image, description for product links |
| **PostgreSQL (Azure)** | Production database |
| **WhiteNoise** | Compressed static files |
| **Gunicorn** | Production WSGI server |

### Environment Variables

| Variable | Purpose |
|----------|---------|
| `DJANGO_PRODUCTION` | `True` → use prodsettings |
| `DJANGO_SECRET_KEY` | Django secret |
| `DJANGO_DEBUG` | Debug flag |
| `DJANGO_ALLOWED_HOSTS` | Comma-separated hosts |
| `FIREBASE_CREDENTIALS` / `FIREBASE_SERVICE_ACCOUNT` | Firebase Admin SDK |
| `AZURE_ACCOUNT_NAME` / `AZURE_ACCOUNT_KEY` / `AZURE_CONTAINER` | Blob storage |
| `AZURE_POSTGRESQL_CONNECTIONSTRING` | Prod Postgres |
| `OPENGRAPH_API_KEY` | opengraph.io API |

### Recent Work

- Open Graph integration for product metadata
- `product_description` field on Product model
- Helper APIs for OG backfill and share repair
- User deletion endpoint + asset cleanup
- `contacts-data-use` legal page
- Product sharing refactor in `healper.py`

---

## How App and Backend Connect

```mermaid
flowchart LR
    A[Flutter App] -->|Firebase Phone OTP| B[Firebase Auth]
    A -->|Bearer ID Token| C[Django API /api/]
    C -->|Verify token| B
    C --> D[(PostgreSQL / SQLite)]
    C --> E[Azure Blob Storage]
    C --> F[Open Graph.io]
    A -->|Hash contacts| C
```

1. App authenticates with Firebase (phone OTP).
2. Firebase ID token is sent as `Authorization: Bearer ...` on every API call.
3. Backend verifies the token, maps Firebase UID → `User`, enforces contact-based visibility for feed/search/products.

---

## Key Files to Read First

### Flutter (`CircleFinds-App/`)

| File | Why |
|------|-----|
| `lib/main.dart` | Entry point |
| `lib/app/app.dart` | Auth gate and root navigation |
| `lib/core/state/session_controller.dart` | Global app state |
| `lib/core/services/api_service.dart` | All REST calls |
| `lib/core/services/contact_service.dart` | Contacts hashing and sync |
| `lib/features/home/app_shell.dart` | Main tab shell |

### Backend (`CircleFindsBackend/`)

| File | Why |
|------|-----|
| `circlefinds/core/models.py` | Data model |
| `circlefinds/core/healper.py` | Sharing / visibility rules |
| `circlefinds/core/views.py` | All API behavior |
| `circlefinds/core/decorators.py` | Auth |
| `circlefinds/core/integrations.py` | Open Graph |
| `circlefinds/circlefinds/settings.py` | Config |
| `circlefinds/circlefinds/urls.py` | Route map |

---

## Notable Details for Bug Fixing

- **Sharing logic** lives in `core/healper.py` — visibility rules and `shared_with` cache updates.
- **Unauthenticated helper endpoints** (`repair-product-shares`, backfill helpers) have no auth — ops-only.
- **Typo in API responses:** `procuct_id` in feed/search payloads.
- **Intro consent** is saved in SharedPreferences but not checked on cold start (users always see intro when logged out).
- **`share_plus`** is in Flutter pubspec but unused in code.
- **Security gap:** helper repair/backfill endpoints should be protected before public exposure.

---

## Quick Start

### Flutter App

```bash
cd CircleFinds-App
flutter pub get
flutter run

#android build
flutter clean
flutter build appbundle --release


#ios build
flutter clean       
flutter build ipa --release  
```

### Backend

```bash
cd CircleFindsBackend/circlefinds
python -m venv venv && source venv/bin/activate
pip install -r requirements.txt
# Configure .env and Firebase credentials in secrets/
python manage.py migrate
python manage.py runserver
```

API at `/api/`, website at `/`.
