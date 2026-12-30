# CircleFinds — Technical Architecture

*Flutter client · Django REST backend · Firebase auth*

## 1. System Overview

- A Flutter mobile app (Android/iOS) is the sole client.
- A Django backend serves both a REST API (`/api/`) and the marketing/legal website (`/`).
- Firebase Authentication owns identity (phone OTP) — the backend never handles passwords or OTP itself; it only verifies Firebase-issued ID tokens on each request.
- Azure Blob Storage holds uploaded media (profile photos, product photos).
- Two Django apps: `core` (all data and API logic) and `frontend` (template-only marketing pages, no models).
- Two independent git repositories — `CircleFinds-App` (Flutter) and `CircleFindsBackend` (Django) — both currently on branch `v3/insta-style`.

### Request flow

1. The app authenticates the user with Firebase (phone OTP) and receives a Firebase ID token.
2. Every API call attaches that token as `Authorization: Bearer <token>`.
3. The Django backend verifies the token via the Firebase Admin SDK, then maps the Firebase UID to a local `core.User` row.
4. The backend reads/writes PostgreSQL (production, on Azure) or SQLite (local dev), and reads/writes media through Azure Blob Storage.
5. Product lookups call out to a third-party Amazon data API (and Open Graph.io as a fallback for non-Amazon links).

## 2. Tech Stack

### Mobile (`CircleFinds-App`)

| Concern | Choice |
|---|---|
| Language / SDK | Dart `^3.10.4`, Flutter |
| State management | `provider` (`ChangeNotifierProvider`) |
| HTTP client | `http` package, wrapped in a single `ApiService` |
| Auth | `firebase_core`, `firebase_auth` (phone OTP) |
| Images | `cached_network_image`, `image_picker` |
| Typography / icons | `google_fonts`, `flutter_svg` |
| Local storage | `shared_preferences` |
| Permissions | `permission_handler` |
| Phone number parsing | `phone_numbers_parser` |
| External links | `url_launcher` |
| Routing | None — imperative `Navigator.push` / `pushAndRemoveUntil` |
| Linting | `flutter_lints` via `analysis_options.yaml` |

### Backend (`CircleFindsBackend`)

| Concern | Choice |
|---|---|
| Framework | Django 5.2.7 |
| API layer | `djangorestframework` (serializers for validation; views are function-based, not DRF viewsets) |
| Auth verification | `firebase_admin` (Firebase Admin SDK) |
| Database | PostgreSQL on Azure (production) / SQLite (local dev) |
| Media storage | `azure-storage-blob` + `django-storages` |
| WSGI server | `gunicorn` |
| Static files | `whitenoise` |
| Outbound HTTP | `requests`, `httpx` |
| HTML parsing | `beautifulsoup4` (Open Graph scraping fallback) |
| Image handling | `Pillow` |

## 3. Repository Layout

| Path | Contents |
|---|---|
| `CircleFinds-App/lib/app/` | Root widget, `MaterialApp`, auth gate, theme |
| `CircleFinds-App/lib/core/` | Config, models, services (API/auth), global session state |
| `CircleFinds-App/lib/features/` | One folder per screen area: auth, home, search, products, profile |
| `CircleFinds-App/lib/shared/` | Reusable widgets and utilities |
| `CircleFindsBackend/circlefinds/core/` | Models, views, serializers, auth decorators, integrations, sharing logic |
| `CircleFindsBackend/circlefinds/frontend/` | Template-only marketing/legal website views |
| `CircleFindsBackend/circlefinds/circlefinds/` | Django project settings, URL root, WSGI/ASGI |

## 4. Mobile App Architecture

- Layered structure: `app/` (root widget + theme), `core/` (config, models, services, state), `features/` (one folder per screen area), `shared/` (reusable widgets/utilities).
- Single source of truth: **`SessionController`** (a `ChangeNotifierProvider`) holds the current Firebase token, the backend `User` profile, and the initializing / needs-registration flags.
- Root auth gate: **`CircleFindsApp._buildHome()`** in `app/app.dart` is the only place that decides between the loading screen, `RegisterPage`, `AppShell`, or `UnauthenticatedEntryPage` — branching purely on `SessionController` state.
- **`ApiService`** centralizes every REST call and attaches the bearer token; no other file talks to the network directly.
- Navigation is imperative (`Navigator.push` / `pushAndRemoveUntil`) — there is no router package and no named-route table.
- `lib/backend/schema/` is inert legacy scaffolding left over from the project's original FlutterFlow generation; all current logic lives under `core/`, `features/`, and `shared/`.
- **`app_config.dart`** has a `useLocalBackend` flag that switches the API base URL between a hardcoded LAN IP (for on-device testing against a local Django server) and the production URL — worth checking before every release build.

## 5. Backend Architecture

- Views are function-based, not DRF class-based viewsets; `djangorestframework` is used mainly for its serializer/validation layer.

### Auth decorators (`core/decorators.py`)

| Decorator | Behavior |
|---|---|
| `firebase_auth_required` | Verifies the Firebase ID token only. |
| `firebase_user_required` | Verifies the token AND loads the matching `core.User` row, injecting `user_obj` / `user_info` into the view. |
| `admin_api_required` | Protects ops-only endpoints behind a shared `X-Admin-Key` header checked against `settings.ADMIN_HELPER_API_KEY`. Fails closed: the endpoint returns 403 outright if that setting isn't configured. |

- Business logic for follow / visibility rules lives in `core/healper.py` (existing filename, unchanged).
- Settings split: `settings.py` (default, SQLite) vs. `prodsettings.py` (PostgreSQL on Azure), switched via the `DJANGO_PRODUCTION` environment variable.

## 6. Data Model

| Model | Key fields | Notes |
|---|---|---|
| `User` | `phone_number_hash`, `user_id` (Firebase UID), `user_name`, first/last name, `country_code`, `gender`, `date_of_birth`, `profile_photo`, `is_private` | Identity/auth lives in Firebase; this is a minimal local profile. `is_private` gates the follow-request flow; `country_code` picks the Amazon marketplace to search. |
| `Follow` | `follower` → `User`, `followee` → `User`, `status` (`pending`/`accepted`) | Directed edge. Unique per `(follower, followee)` pair; a DB constraint blocks self-follow. Public followees auto-accept; private followees require an explicit accept. |
| `Product` | `source` (`amazon`/`other`), `external_id` (ASIN), `product_title`, `description`, `category`, `link`, `photo` | Unique constraint on `(source, external_id)` when `external_id` is set — this is what stops N users reviewing the same Amazon item from creating N duplicate catalog rows. |
| `Review` | `user` → `User`, `product` → `Product`, `rating`, `review_text` | Unique per `(user, product)` — one review per user per product, editable in place. |

## 7. Key API Surface (`/api/`)

| Area | Endpoints |
|---|---|
| Account | `user/register/`, `self/`, `user/delete/` |
| Social graph | `users/search/`, `users/suggestions/`, `users/<id>/`, `users/<id>/follow/`, `users/<id>/followers/`, `users/<id>/following/`, `follow-requests/`, `follow-requests/<id>/respond/` |
| Products & reviews | `products/search/`, `products/search-by-url/`, `products/<id>/reviews/`, `reviews/`, `reviews/<id>/` |
| Feed & search | `feed/`, `search/` |
| Ops (admin-key protected) | `helper/backfill-product-descriptions/`, `helper/backfill-product-images/` |

## 8. Third-Party Integrations

| Integration | Purpose |
|---|---|
| Firebase Admin SDK | Verifies client-issued ID tokens on every authenticated request; no server-side session state. |
| Azure Blob Storage | Stores profile and product photos, via `django-storages`. |
| RapidAPI – Real-Time Amazon Data | Primary product search/lookup (by keyword or by product URL); returns title, image, category, ASIN. |
| Open Graph.io | Fallback metadata fetch (title/image/description) for non-Amazon product links. |

## 9. Infrastructure & Deployment

- Backend deploys to an Azure Web App via GitHub Actions: pushes to `main` deploy to the production slot, pushes to `dev` deploy to a separate dev slot.
- Each deploy installs dependencies, runs `collectstatic` and `migrate`, then ships the build artifact.
- Static files are served via WhiteNoise; the production WSGI server is Gunicorn.
- Local development uses SQLite and `python manage.py runserver` — no background job queue or async task runner; the backend is synchronous request/response only.

## 10. Current Development State & Notable Gaps

- Both repositories are on branch `v3/insta-style`, mid-pivot to the follow-based model described in this document — each currently has uncommitted local changes in this area (e.g. a new review/Amazon-product path on the client, an unapplied migration on the backend).
- No automated test coverage beyond generated scaffolding (a single widget test on the client; minimal `tests.py` files on the backend) — the follow / review / search logic itself is untested.
- Ops/helper endpoints are gated by a single shared admin key rather than per-admin-user authentication.
- No rate limiting, background job queue, or push notification system currently exists in the codebase.
