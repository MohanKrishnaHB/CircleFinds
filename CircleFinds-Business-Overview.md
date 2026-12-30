# CircleFinds — Business Overview

*Social product discovery through people you trust*

## 1. Executive Summary

CircleFinds is a mobile app where people discover products through the recommendations of people they actually know and follow, rather than through anonymous reviews or algorithm-driven ads. It pairs a familiar social-network structure — profiles, following, follow requests, public and private accounts — with a structured, shared product catalog (initially built around Amazon listings), so that a user's feed is made up of real ratings and reviews from their own network instead of the open public.

## 2. The Problem

- Online reviews are increasingly unreliable — fake reviews, incentivized reviews, and reviews from unknown strangers make it hard to know what to actually trust.
- Recommendation engines are optimized for engagement and ad revenue, not for what's genuinely good — they surface what's promoted, not necessarily what's worth buying.
- The recommendation people trust most — a friend's honest opinion — has no dedicated home online today; it's scattered across texts, calls, and casual conversation, and is lost as soon as the conversation ends.

## 3. The Solution

CircleFinds turns product recommendations into a social feed. A user:

- Builds a personal network by following other users — public accounts are open to follow, private accounts require the owner to approve a follow request.
- Posts a rating and written review for a product they've bought or used.
- Sees a home feed made up only of products reviewed by people they follow.
- Can search the product catalog and search for other users directly.

Because the underlying product catalog is deduplicated — the same Amazon item reviewed by many different people maps to one shared catalog entry, not many separate copies — the product is structurally positioned to eventually show things like "4 people you follow rated this 4.5 stars," rather than just a single isolated opinion.

## 4. How It Works — User Journey

1. Sign up with a phone number, verified by one-time passcode.
2. Choose a username and complete a short profile — name, photo, gender, date of birth — and set the account to public or private.
3. Find people to follow, via direct search or suggestions.
4. If following a private account, wait for the account owner to accept the follow request.
5. Browse the home feed: products reviewed by people the user follows, most recent first.
6. Add a review for a product — look it up by name or paste a product link (Amazon listings resolve automatically to title, image and category; other links use a generic preview) — then add a personal rating and written review.
7. Manage everything posted from "My Products," and view other users' profiles and their reviews.

## 5. Core Features

| Feature | What it does |
|---|---|
| Phone-based sign-in | Verified by one-time passcode — no passwords to manage. |
| Public / private profiles | Instagram-style visibility control over who can follow and see a user's activity. |
| Follow & follow requests | Directed relationships between users, with an approval step for private accounts. |
| Home feed | A feed built from the reviews of people a user follows, not the open public. |
| Product search | Look up real product listings (starting with Amazon) by keyword or link. |
| Ratings & reviews | One editable review per user per product. |
| Deduplicated catalog | The same product reviewed by many people is one catalog entry, not many duplicates. |
| User search & suggestions | Find and follow specific people. |
| Profile management | Edit profile, manage followers/following, delete account. |

## 6. Target Audience

- Everyday online shoppers who are skeptical of public reviews and want opinions from people they actually trust.
- Early adopters within tight social circles — friends, family, colleagues — since the app's value grows as more of a user's real-world network joins. Early growth is likely to come from invite-driven, circle-based adoption rather than broad public discovery.

## 7. Differentiation

| Source | Trust model |
|---|---|
| Amazon / marketplace reviews | Public, from strangers, prone to manipulation; not personalized to who the reader trusts. |
| Influencer content (Instagram, TikTok) | One-directional broadcast, often sponsored, not tied to a structured or comparable product catalog. |
| CircleFinds | A real social graph (following, not just broadcasting) combined with a structured, deduplicated product catalog — reviews are tied to both real relationships and real catalog items. |

## 8. Potential Business Model

> The directions below are possibilities worth evaluating — no monetization is implemented in the product today.

- **Affiliate commissions** — product links point to Amazon listings, a natural fit for an affiliate program (e.g. Amazon Associates) on outbound clicks.
- **Premium features** — enhanced privacy controls, verified-reviewer badges, or advanced profile customization.
- **Brand partnerships** — aggregated, privacy-safe trend data ("what's trending in your circle") could be valuable to brands, subject to appropriate privacy safeguards.

## 9. Current Status

The product has already gone through two major iterations: an initial FlutterFlow-generated prototype, a hand-written rewrite built around a phone-contacts-based sharing model, and the current rewrite built around the Instagram-style follow model described in this document. A working backend is deployed with separate production and development environments, and the mobile app is functional on both Android and iOS. Development is active and ongoing, with the follow/review model as the current direction.

## 10. Open Questions & Risks

- **Cold start** — a social app needs a critical mass of a user's real contacts to be valuable; an invite / go-to-market strategy is not addressed by the product itself yet.
- Dependence on a third-party data provider for Amazon product search — cost and reliability at scale are unproven.
- No monetization is implemented yet.
- Content moderation and abuse handling for a public-facing social feed have not been addressed in the current feature set.
