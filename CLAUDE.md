# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Workspace layout

This directory is a single git repository (monorepo, default branch `main`) holding both the app and the backend. There is no shared build system tying them together. Old per-project histories live in the original `CircleFinds-App` / `CircleFindsBackend` GitHub repos; this repo started fresh from their `feature/guest-mode` branches. There is no CI (GitHub Actions were removed).

| Path | What it is |
|------|------------|
| `CircleFinds-App/` | Flutter mobile app (Android/iOS) |
| `CircleFindsBackend/` | Django REST backend + marketing website |
| `store-assets/`, `screenshots/` | App Store / Play Store assets |
| `backup/` | Local data dumps — gitignored, never commit |
| `prompts/` | Loose `.txt` prompt/notes files, unrelated to either app |
| `CircleFinds-OVERVIEW.md` | A prior architecture writeup — **stale**: it describes an older contacts-sharing model (`Contact`, MD5 contact hashing, `/contacts/` sync) that has since been replaced by an Instagram-style follow model. Don't trust it for current API/data-model details; this CLAUDE.md reflects the current code. |

Run git from anywhere in the repo; `cd` into `CircleFinds-App/` or `CircleFindsBackend/circlefinds/` before build commands. Secrets (`CircleFindsBackend/circlefinds/secrets/`, `.env`, signing keys) are gitignored and must stay local.

## CircleFinds-App (Flutter)

### Commands

```bash
cd CircleFinds-App
flutter pub get              # install deps
flutter run                  # run on connected device/simulator
flutter analyze              # lint (rules: analysis_options.yaml, flutter_lints)
flutter test                 # run tests (only test/widget_test.dart exists today)
flutter test test/widget_test.dart   # run a single test file

flutter clean && flutter build appbundle --release   # Android release build
flutter clean && flutter build ipa --release         # iOS release build
```

SDK: Dart `^3.10.4`. State management is `provider`; there is no `go_router` — navigation is imperative (`Navigator.push` / `pushAndRemoveUntil`).

### Architecture

- `lib/main.dart` — entry point: `Firebase.initializeApp()` then `runApp(CircleFindsApp())`.
- `lib/app/app.dart` — the single auth gate. `CircleFindsApp._buildHome()` branches on `SessionController` state: initializing → loading screen, authenticated + needs registration → `RegisterPage`, authenticated + has profile → `AppShell`, else → `UnauthenticatedEntryPage`. This is the only place root navigation decisions are made.
- `lib/core/state/session_controller.dart` — global app state via `ChangeNotifierProvider`. Owns the current Firebase token, backend `User` profile, and `isInitializing`/`needsRegistration` flags that drive the auth gate above.
- `lib/core/services/api_service.dart` — all REST calls to the Django backend; attaches `Authorization: Bearer <firebase_id_token>`.
- `lib/core/services/auth_service.dart` — Firebase phone-OTP flow.
- `lib/core/config/app_config.dart` — brand constants, Firebase options, and `baseUrl`. **`useLocalBackend` toggles between a hardcoded local-network IP and the production `https://circlefinds.com/api`** — check this before release builds or when API calls unexpectedly hit/miss a local dev server.
- `lib/features/` — one folder per feature area: `auth` (intro/login/OTP/username/registration), `home` (`app_shell.dart` = bottom-tab shell + feed), `search`, `products` (edit/detail/my-products; includes an `add_review/` sub-flow), `profile` (profile, update-profile, follow list, follow requests, other users' profiles).
- `lib/backend/schema/` — leftover generated code from the project's original FlutterFlow scaffold; the hand-written app now lives under `core/`/`features/`/`shared/`.

## CircleFindsBackend (Django)

### Commands

```bash
cd CircleFindsBackend/circlefinds
python -m venv venv && source venv/bin/activate
pip install -r requirements.txt
python manage.py migrate
python manage.py runserver           # local dev server, SQLite by default

python manage.py test                # run all tests (core/tests.py, frontend/tests.py)
python manage.py test core.tests     # run a single app's tests
python manage.py makemigrations core # after changing core/models.py
```

Set `DJANGO_PRODUCTION=True` to switch `settings.py` → `prodsettings.py` (PostgreSQL on Azure) instead of local SQLite. Firebase Admin credentials are expected under `secrets/`.

### Architecture

Two Django apps under `circlefinds/`: `core` (all API/data logic) and `frontend` (template-only marketing/legal pages, no models). Root `urls.py` mounts `frontend.urls` at `/`, `core.urls` at `/api/`.

**Data model** (`core/models.py`):
- `User` — minimal profile keyed by Firebase `user_id`; identity/auth lives in Firebase, not here. Has `is_private` (gates follow behavior) and `country_code` (picks which Amazon marketplace to search).
- `Follow` — directed `follower → followee` edge with `status` (`pending`/`accepted`). Requests to public accounts auto-accept; private accounts require the followee to respond (`respond_follow_request_view`). This replaced the old `Contact`-based sharing model entirely.
- `Product` — a deduped catalog entry (title/description/photo/link), not owned by a single user. `source`/`external_id` uniquely identify Amazon items (ASIN) so repeat reviews of the same product don't create duplicates.
- `Review` — one user's rating + text for a `Product`; unique per `(user, product)`.

**Auth** (`core/decorators.py`): `firebase_auth_required` verifies the bearer token only; `firebase_user_required` additionally loads the local `User` row and injects `user_obj`/`user_info` into the view. Ops-only endpoints (OG/description/image backfills) use `admin_api_required`, which checks an `X-Admin-Key` header against `settings.ADMIN_HELPER_API_KEY` and is disabled entirely (403) if that setting is unset.

**Key routes** (`core/urls.py`, all under `/api/`): `user/register/`, `self/`, `products/search/` + `products/search-by-url/` (Amazon lookups via `core/integrations.py`), `products/<id>/reviews/`, `reviews/`, `search/`, `feed/`, `users/search/`, `users/<id>/` + `follow/` + `followers/` + `following/`, `follow-requests/` (+ `respond/`).

**Sharing/visibility logic** lives in `core/healper.py` (note the filename typo — it's intentional/existing, not a typo to "fix" incidentally).

## Cross-repo integration

The Flutter app authenticates via Firebase phone OTP, then sends the Firebase ID token as `Authorization: Bearer <token>` on every Django API call; the backend verifies it via `firebase_admin` and maps the Firebase UID to a local `core.User` row. When changing request/response shapes, both `CircleFindsBackend/circlefinds/core/views.py` (and `serializers.py`) and `CircleFinds-App/lib/core/services/api_service.dart` need to stay in sync — there's no shared schema/codegen between them.
