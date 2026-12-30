
import base64
import hashlib
import html
import ipaddress
import json
import re
import socket

import requests
from bs4 import BeautifulSoup
from curl_cffi import requests as curl_requests
from urllib.parse import quote, urljoin, urlparse

from django.conf import settings
from django.core.cache import cache

AMAZON_TOKEN_URL = 'https://api.amazon.com/auth/o2/token'
AMAZON_CREATORSAPI_BASE = 'https://creatorsapi.amazon/catalog/v1'
AMAZON_MARKETPLACE = 'www.amazon.in'
AMAZON_TOKEN_CACHE_KEY = 'amazon_creatorsapi_access_token'
SERPAPI_SEARCH_URL = 'https://serpapi.com/search.json'
AMAZON_AUTOCOMPLETE_CACHE_SECONDS = 24 * 60 * 60
# SerpAPI reports "Amazon autocomplete is currently unavailable for amazon.in",
# so completions come from amazon.com even though product search uses
# AMAZON_MARKETPLACE — they're generic query phrases, so still useful.
AMAZON_AUTOCOMPLETE_DOMAIN = 'amazon.com'

# ASIN embedded in a canonical Amazon product URL: /dp/<ASIN>/, /gp/product/<ASIN>/, /product/<ASIN>/.
_ASIN_URL_PATTERN = re.compile(r'/(?:dp|gp/product|product)/([A-Za-z0-9]{10})', re.IGNORECASE)
# Amazon's own sites and share-link domains (amzn.in/d/..., amzn.to,
# a.co, link.amazon) — anything else isn't worth following redirects for.
_AMAZON_HOST_PATTERN = re.compile(r'(?:^|\.)(?:amazon\.(?:[a-z]{2,3}|co\.[a-z]{2}|com\.[a-z]{2})|amzn\.[a-z]{2,3}|a\.co|link\.amazon)$', re.IGNORECASE)


def _amazon_credentials_pair():
    return (settings.AMAZON_CREDENTIAL_ID.strip(), settings.AMAZON_CREDENTIAL_SECRET.strip())


def _creatorsapi_access_token(force_refresh=False):
    if not force_refresh:
        cached = cache.get(AMAZON_TOKEN_CACHE_KEY)
        if cached:
            return cached

    client_id, client_secret = _amazon_credentials_pair()
    response = requests.post(
        AMAZON_TOKEN_URL,
        json={
            'grant_type': 'client_credentials',
            'client_id': client_id,
            'client_secret': client_secret,
            'scope': 'creatorsapi::default',
        },
        timeout=20,
    )
    response.raise_for_status()
    data = response.json()
    token = data['access_token']
    ttl = max(int(data.get('expires_in', 3600)) - 60, 60)
    cache.set(AMAZON_TOKEN_CACHE_KEY, token, ttl)
    return token


def _creatorsapi_request(operation, body, timeout=20):
    """POST to a Creator API catalog operation, retrying once with a forced
    token refresh on 401. Non-2xx responses raise via raise_for_status, same
    contract as the old RapidAPI helper (callers wrap this in try/except
    requests.RequestException)."""
    url = f'{AMAZON_CREATORSAPI_BASE}/{operation}'

    def _post(token):
        return requests.post(
            url,
            json=body,
            headers={
                'Authorization': f'Bearer {token}',
                'Content-Type': 'application/json',
                'x-marketplace': AMAZON_MARKETPLACE,
            },
            timeout=timeout,
        )

    response = _post(_creatorsapi_access_token())
    if response.status_code == 401:
        response = _post(_creatorsapi_access_token(force_refresh=True))

    response.raise_for_status()
    return response.json()


def _light_amazon_search_item(item):
    image = (((item.get('images') or {}).get('primary') or {}).get('medium') or {})
    title = (((item.get('itemInfo') or {}).get('title') or {}).get('displayValue') or '')
    return {
        'asin': item.get('asin', ''),
        'title': title,
        'image': image.get('url', ''),
        'link': item.get('detailPageURL', ''),
    }


def _detailed_amazon_product(item, fallback_asin=''):
    item_info = item.get('itemInfo') or {}
    title = (item_info.get('title') or {}).get('displayValue') or ''
    features = (item_info.get('features') or {}).get('displayValues') or []
    description = '. '.join(f.strip().rstrip('.') for f in features if f and f.strip())
    image = ((((item.get('images') or {}).get('primary') or {}).get('large')) or {}).get('url', '')

    return {
        'source': 'amazon',
        'external_id': item.get('asin') or fallback_asin,
        'title': title,
        'description': description,
        # browseNodeInfo.browseNodes returns internal marketing/deal buckets
        # ("Crashing Store", "BTS GDN", ...), not a real product category —
        # verified against live responses, no root nodes ever came back to
        # anchor on. Not requesting that resource at all; category stays blank,
        # same as the pre-existing OpenGraph fallback path already does.
        'category': '',
        'image': image,
        'link': item.get('detailPageURL', ''),
    }


def amazon_search_products(query, page=1, timeout=20):
    """Light search results: title + image only (no price, no rating —
    the Creator API has no rating/review-count resource)."""
    page = max(1, int(page or 1))
    if page > 10:
        # Amazon hard-caps itemPage at 10.
        return []

    body = {
        'partnerTag': settings.AMAZON_ASSOCIATES_PARTNER_TAG,
        'keywords': query,
        'itemCount': 10,
        'itemPage': page,
        'marketplace': AMAZON_MARKETPLACE,
        'resources': ['images.primary.medium', 'itemInfo.title'],
    }
    data = _creatorsapi_request('searchItems', body, timeout)
    items = ((data or {}).get('searchResult') or {}).get('items') or []
    return [_light_amazon_search_item(item) for item in items]


def amazon_autocomplete_keywords(query, timeout=5):
    """Amazon's own search-box completions (via SerpAPI). Only KEYWORD entries are kept — WIDGET
    rows are category facets, not queries. Cached per query since SerpAPI
    bills per call and the app fires this on every debounced keystroke.
    Returns [] when unconfigured or on any failure."""
    if not settings.SERPAPI_API_KEY:
        return []
    cache_key = f'amazon_autocomplete:{quote(query.strip().lower())}'
    cached = cache.get(cache_key)
    if cached is not None:
        return cached

    try:
        response = requests.get(
            SERPAPI_SEARCH_URL,
            params={
                'engine': 'amazon_autocomplete',
                'k': query,
                'amazon_domain': AMAZON_AUTOCOMPLETE_DOMAIN,
                'api_key': settings.SERPAPI_API_KEY,
            },
            timeout=timeout,
        )
        response.raise_for_status()
        data = response.json()
    except (requests.RequestException, ValueError):
        return []

    keywords = []
    for suggestion in data.get('suggestions') or []:
        value = html.unescape(suggestion.get('value') or '').strip()
        if suggestion.get('type') == 'KEYWORD' and value:
            keywords.append(value)
    cache.set(cache_key, keywords, AMAZON_AUTOCOMPLETE_CACHE_SECONDS)
    return keywords


def amazon_product_details(asin, timeout=20):
    """Full product detail, normalized to the shape we store."""
    body = {
        'itemIds': [asin],
        'partnerTag': settings.AMAZON_ASSOCIATES_PARTNER_TAG,
        'resources': [
            'itemInfo.title',
            'itemInfo.features',
            'images.primary.large',
        ],
    }
    data = _creatorsapi_request('getItems', body, timeout)
    # Verified against a live response: the actual key is "itemsResult",
    # not "itemResults" as Amazon's own docs example shows.
    items = ((data or {}).get('itemsResult') or {}).get('items') or []
    if not items:
        return None
    return _detailed_amazon_product(items[0], fallback_asin=asin)


def _resolve_redirect(url, timeout, max_hops=5):
    """Follow redirects to a canonical URL (e.g. amzn.to short links), one
    hop at a time, without downloading the final page. GET rather than
    HEAD: amzn.in/d/... answers HEAD with a 404, and dl.flipkart.com
    share links never answer it at all."""
    for _ in range(max_hops):
        if not _public_http_url(url):
            break
        try:
            response = requests.get(url, allow_redirects=False, timeout=timeout, stream=True)
            response.close()
        except requests.RequestException:
            break
        location = response.headers.get('location')
        if not (response.is_redirect and location):
            break
        url = urljoin(url, location)
    return url


def amazon_scrape_by_url(url, timeout=20):
    """
    Resolve a pasted product link.

    Returns {'type': 'detailed', 'product': {...}} for a recognized Amazon
    product URL. Returns None when the URL isn't Amazon (or isn't a shape we
    recognize) or nothing usable came back — callers already fall back to
    get_link_metadata in that case, unchanged.
    """
    if not _AMAZON_HOST_PATTERN.search(urlparse(url).hostname or ''):
        return None
    resolved_url = _resolve_redirect(url, timeout=min(timeout, 10))

    match = _ASIN_URL_PATTERN.search(resolved_url)
    if not match:
        return None

    asin = match.group(1).upper()
    try:
        product = amazon_product_details(asin, timeout=timeout)
    except requests.RequestException:
        return None

    if not product or not product.get('title'):
        return None
    if not product.get('link'):
        product['link'] = resolved_url
    return {'type': 'detailed', 'product': product}


# -------------------- FLIPKART AFFILIATE API --------------------

FLIPKART_API_BASE = 'https://affiliate-api.flipkart.net/affiliate/1.0'
# Product pages carry the product id as ?pid=, e.g.
# flipkart.com/boat-airdopes-.../p/itmd6b839c49e815?pid=ACCH9K5BHNFZQGFZ.
_FLIPKART_PID_PATTERN = re.compile(r'[?&]pid=([A-Za-z0-9]{10,20})')


def flipkart_configured():
    return bool(settings.FLIPKART_AFFILIATE_ID and settings.FLIPKART_AFFILIATE_TOKEN)


def _flipkart_request(path, params, timeout):
    response = requests.get(
        f'{FLIPKART_API_BASE}/{path}',
        params=params,
        headers={
            'Fk-Affiliate-Id': settings.FLIPKART_AFFILIATE_ID,
            'Fk-Affiliate-Token': settings.FLIPKART_AFFILIATE_TOKEN,
        },
        timeout=timeout,
    )
    response.raise_for_status()
    return response.json()


def _clean_flipkart_text(text):
    # The feed has mis-encoded characters ("boAt�s") — drop them.
    return (text or '').replace('�', '').strip()


def _flipkart_image(base, size):
    images = base.get('imageUrls') or {}
    return images.get(size) or next(iter(images.values()), '')


def _flipkart_variant_key(title):
    # Colour/size variants differ only in the trailing "(Deep Blue, In the Ear)".
    return re.sub(r'\([^)]*\)\s*$', '', title).strip().lower()


def flipkart_search_products(query, timeout=20):
    """Light search results in the same shape as amazon_search_products.
    Flipkart's search has no paging — one page of up to 10 — and lists each
    colour variant separately, so variants are collapsed to the first."""
    if not flipkart_configured():
        return []
    data = _flipkart_request('search.json', {'query': query, 'resultCount': 10}, timeout)
    results, seen = [], set()
    for item in (data or {}).get('products') or []:
        base = item.get('productBaseInfoV1') or {}
        title = _clean_flipkart_text(base.get('title'))
        key = _flipkart_variant_key(title)
        if not base.get('productId') or not title or key in seen:
            continue
        seen.add(key)
        results.append({
            'source': 'flipkart',
            'asin': base['productId'],
            'title': title,
            'image': _flipkart_image(base, '400x400'),
            'link': base.get('productUrl', ''),
        })
    return results


def flipkart_product_details(pid, timeout=20):
    """Full product detail, normalized to the shape we store."""
    if not flipkart_configured():
        return None
    try:
        data = _flipkart_request('product.json', {'id': pid}, timeout)
    except requests.HTTPError as e:
        if e.response is not None and e.response.status_code in (400, 404):
            return None
        raise
    base = (data or {}).get('productBaseInfoV1') or {}
    title = _clean_flipkart_text(base.get('title'))
    if not title:
        return None
    description = _clean_flipkart_text(base.get('productDescription'))
    if not description:
        specs = ((data.get('categorySpecificInfoV1') or {}).get('keySpecs')) or []
        description = '. '.join(_clean_flipkart_text(s).rstrip('.') for s in specs if s and s.strip())
    return {
        'source': 'flipkart',
        'external_id': base.get('productId') or pid,
        'title': title,
        'description': description,
        # Left blank, same as Amazon products.
        'category': '',
        'image': _flipkart_image(base, '800x800'),
        'link': base.get('productUrl', ''),
    }


def flipkart_scrape_by_url(url, timeout=20):
    """Same contract as amazon_scrape_by_url, for flipkart.com links
    (including dl.flipkart.com / fkrt.it share links, which redirect to the
    product page). None when it isn't a Flipkart product link."""
    if not flipkart_configured():
        return None
    host = (urlparse(url).hostname or '').lower()
    if not (host == 'fkrt.it' or host.endswith('flipkart.com')):
        return None
    match = _FLIPKART_PID_PATTERN.search(url)
    if not match:
        match = _FLIPKART_PID_PATTERN.search(_resolve_redirect(url, timeout=min(timeout, 10)))
    if not match:
        return None
    try:
        product = flipkart_product_details(match.group(1).upper(), timeout=timeout)
    except requests.RequestException:
        return None
    if not product:
        return None
    if not product.get('link'):
        product['link'] = url
    return {'type': 'detailed', 'product': product}


# A share-sheet payload (or a manually pasted snippet) is often free text
# wrapped around the actual link — e.g. "Check out this product: <url>" —
# not a bare URL, and the client passes that raw text straight through.
# Pulling the URL out here (rather than in the app) covers every path that
# can hand us a raw string, regardless of where it came from.
_URL_IN_TEXT_PATTERN = re.compile(r'https?://\S+')


def extract_first_url(text):
    """Returns the first URL found in free text, with common trailing
    sentence punctuation stripped. Returns the input unchanged if it
    doesn't contain a URL at all."""
    match = _URL_IN_TEXT_PATTERN.search(text or '')
    if not match:
        return text
    return match.group(0).rstrip('.,;:!?)]}"\'')


# -------------------- ANY OTHER PRODUCT LINK --------------------
#
# Title, image and description for a link that isn't Amazon or Flipkart
# (other stores, brands' own sites), in two steps:
#   1. Fetch the page ourselves, presenting as Chrome (curl_cffi copies
#      Chrome's TLS fingerprint, which gets past the bot checks that turn
#      plain `requests` away — Myntra, Nykaa, Reliance Digital, Shopify
#      stores), and read what the store publishes for Google Shopping and
#      link previews: schema.org Product JSON-LD, then Open Graph tags.
#   2. When that's blocked (Ajio, Akamai-protected sites) or comes back
#      incomplete, ask Zyte API: it fetches through its own proxies and
#      returns the page plus its AI-extracted product fields. Its page is
#      read the same way first — stores' own data beats the AI's guess —
#      and the AI fields fill whatever's still missing. Billed per
#      successful request, so step 1 keeps most links free.

ZYTE_EXTRACT_URL = 'https://api.zyte.com/v1/extract'
LINK_METADATA_CACHE_SECONDS = 24 * 60 * 60
_MAX_REDIRECTS = 5


def _public_http_url(url):
    """Whether url is http(s) to a public address — the server fetches
    whatever link a user pastes, so never let one reach localhost, the
    private network or the cloud metadata service."""
    parsed = urlparse(url)
    if parsed.scheme not in ('http', 'https') or not parsed.hostname:
        return False
    try:
        addresses = socket.getaddrinfo(parsed.hostname, parsed.port or 443)
        return all(ipaddress.ip_address(info[4][0]).is_global for info in addresses)
    except (socket.gaierror, UnicodeError, ValueError):
        # ValueError: an unparseable or scoped (fe80::1%en0) address.
        return False


def _fetch_page_directly(url, timeout):
    """The page's HTML and final URL, following redirects only to public
    addresses; (None, url) when it's blocked, not HTML or unreachable."""
    for _ in range(_MAX_REDIRECTS + 1):
        if not _public_http_url(url):
            return None, url
        try:
            response = curl_requests.get(
                url, impersonate='chrome', timeout=timeout, allow_redirects=False,
            )
        except curl_requests.RequestsError:
            return None, url
        location = response.headers.get('location')
        if 300 <= response.status_code < 400 and location:
            url = urljoin(url, location)
            continue
        if response.status_code != 200 or 'html' not in response.headers.get('content-type', ''):
            return None, url
        return response.text, url
    return None, url


def _json_ld_products(soup):
    """Every schema.org Product / ProductGroup object in the page's JSON-LD,
    including ones nested in @graph or lists."""
    found = []
    for tag in soup.find_all('script', type='application/ld+json'):
        try:
            stack = [json.loads(tag.string or '')]
        except ValueError:
            continue
        while stack:
            node = stack.pop()
            if isinstance(node, list):
                stack.extend(node)
            elif isinstance(node, dict):
                types = node.get('@type')
                types = types if isinstance(types, list) else [types]
                if 'Product' in types or 'ProductGroup' in types:
                    found.append(node)
                stack.extend(v for k, v in node.items() if k in ('@graph', 'hasVariant'))
    return found


def _first_image(value):
    """A JSON-LD image: a URL, an ImageObject, or a list of either."""
    if isinstance(value, list):
        return next((img for img in map(_first_image, value) if img), '')
    if isinstance(value, dict):
        return value.get('url') or value.get('contentUrl') or ''
    return value if isinstance(value, str) else ''


def _clean_text(value):
    if not isinstance(value, str):
        return ''
    return html.unescape(re.sub(r'<[^>]+>', ' ', value)).replace('\xa0', ' ').strip()


def _parse_product_page(page_html, page_url):
    """{'title', 'image', 'description'} from a product page's markup —
    JSON-LD Product first (the store's own catalog data), then Open Graph
    and Twitter card tags, then <title> / meta description."""
    soup = BeautifulSoup(page_html, 'html.parser')

    def meta(*names):
        for name in names:
            tag = soup.find('meta', attrs={'property': name}) or soup.find('meta', attrs={'name': name})
            if tag and _clean_text(tag.get('content')):
                return _clean_text(tag.get('content'))
        return ''

    product = next(iter(_json_ld_products(soup)), {})
    title = (
        _clean_text(product.get('name'))
        or meta('og:title', 'twitter:title')
        or _clean_text(soup.title.string if soup.title else '')
    )
    image = _first_image(product.get('image')) or meta('og:image', 'og:image:url', 'twitter:image')
    # Some stores (Myntra, Nykaa) put the product name in the description
    # field too — skip any that just repeat the title.
    description = next((
        text for text in (
            _clean_text(product.get('description')),
            meta('og:description', 'twitter:description', 'description'),
        )
        if text and text.lower() != title.lower()
    ), '')
    return {
        'title': title,
        'image': urljoin(page_url, image) if image else '',
        'description': description,
    }


# Zyte's two ways of loading a page, tried in order: the raw page first —
# several times cheaper and faster, and stores still ship their product
# data in it — then a real browser (~30-40s) for sites that turn the raw
# fetch away (Ajio answers it with Zyte's 520 "Website Ban").
_ZYTE_MODES = (
    ('httpResponseBody', 30),
    ('browserHtml', 90),
)


def _zyte_request(url, mode, timeout):
    try:
        response = requests.post(
            ZYTE_EXTRACT_URL,
            auth=(settings.ZYTE_API_KEY, ''),
            json={
                'url': url,
                mode: True,
                'product': True,
                'productOptions': {'extractFrom': mode},
            },
            timeout=timeout,
        )
        response.raise_for_status()
        return response.json()
    except (requests.RequestException, ValueError):
        return None


def _zyte_product(url):
    """(page_html, ai_fields) from Zyte API, or (None, {}) when it isn't
    configured or the page couldn't be fetched."""
    if not settings.ZYTE_API_KEY:
        return None, {}
    for mode, timeout in _ZYTE_MODES:
        data = _zyte_request(url, mode, timeout)
        if data:
            break
    else:
        return None, {}
    if mode == 'httpResponseBody':
        page_html = base64.b64decode(data[mode]).decode('utf-8', 'replace') if data.get(mode) else None
    else:
        page_html = data.get(mode)
    product = data.get('product') or {}
    return page_html, {
        'title': _clean_text(product.get('name')),
        'image': (product.get('mainImage') or {}).get('url') or '',
        'description': _clean_text(product.get('description')),
    }


def _fill_missing(details, more):
    return {key: details.get(key) or more.get(key) or '' for key in ('title', 'image', 'description')}


def get_link_metadata(url, timeout=30):
    """{'title', 'image', 'description'} for any product link, each '' when
    nothing could be found. Cached for a day, so re-pasting a link doesn't
    pay for another Zyte request."""
    cache_key = 'link_metadata:' + hashlib.sha256(url.encode()).hexdigest()
    cached = cache.get(cache_key)
    if cached is not None:
        return cached

    details = {}
    page_html, final_url = _fetch_page_directly(url, timeout=min(timeout, 10))
    if page_html:
        details = _parse_product_page(page_html, final_url)

    if not (details.get('title') and details.get('image')):
        zyte_html, zyte_fields = _zyte_product(final_url)
        if zyte_html:
            details = _fill_missing(details, _parse_product_page(zyte_html, final_url))
        details = _fill_missing(details, zyte_fields)

    details = _fill_missing(details, {})
    if details['title'] or details['image']:
        cache.set(cache_key, details, LINK_METADATA_CACHE_SECONDS)
    return details


# -----------------------------------------------------------
# OPENAI (product AI summary feature)
# -----------------------------------------------------------
OPENAI_RESPONSES_URL = 'https://api.openai.com/v1/responses'
OPENAI_MODEL = 'gpt-6-luna'


def _openai_headers():
    return {
        'Content-Type': 'application/json',
        'Authorization': f'Bearer {settings.OPENAI_API_KEY}',
    }


def _openai_output_text(payload):
    """Pulls the final assistant message's text out of a Responses API
    payload — `output` also carries reasoning/web_search_call entries
    ahead of the actual message, so scan from the end for the real one."""
    for item in reversed(payload.get('output') or []):
        if item.get('type') != 'message':
            continue
        for part in item.get('content') or []:
            if part.get('type') == 'output_text':
                text = (part.get('text') or '').strip()
                if text:
                    return text
    return ''


# Strips inline markdown citation links the model adds despite being told
# not to (e.g. "([walmart.com](https://...))" or a bare "[text](url)") —
# cheaper and more reliable than relying on prompt compliance alone.
_MARKDOWN_LINK_PATTERN = re.compile(r'\(?\[[^\]]*\]\([^)]*\)\)?')


def _strip_markdown_links(text):
    return re.sub(r'\s{2,}', ' ', _MARKDOWN_LINK_PATTERN.sub('', text)).strip()


def openai_summarize_community_reviews(product_title, review_texts, timeout=30):
    """Plain (no web search) summary of CircleFinds' own reviews for a
    product — cheap and fast, no browsing involved. `review_texts` are
    raw review bodies; empty/blank ones are skipped. Returns '' if there's
    nothing worth summarizing."""
    excerpts = [t.strip() for t in review_texts if t and t.strip()]
    if not excerpts:
        return ''

    response = requests.post(
        OPENAI_RESPONSES_URL,
        headers=_openai_headers(),
        json={
            'model': OPENAI_MODEL,
            'max_output_tokens': 400,
            'instructions': (
                'You summarize real customer reviews for buyers. Given a product title and a list of review '
                'excerpts, write a short summary of what reviewers are saying — common praise, common '
                'complaints, and the overall sentiment. Do not list product specifications. Plain text only, '
                'no markdown, no links. Keep it under 120 words.'
            ),
            'input': f'Product: {product_title}\n\nReviews:\n' + '\n'.join(f'- {t}' for t in excerpts),
        },
        timeout=timeout,
    )
    response.raise_for_status()
    return _strip_markdown_links(_openai_output_text(response.json()))


# Fixed field order matches how the app renders the internet summary: the
# overall rating first (highlighted), then expert verdict, then per-site
# e-commerce ratings, pros and cons last.
INTERNET_SUMMARY_FIELDS = ('overall_rating', 'expert_verdict', 'ecommerce_ratings', 'pros', 'cons')

_INTERNET_SUMMARY_SCHEMA = {
    'type': 'object',
    'properties': {
        'overall_rating': {
            'type': 'string',
            'description': "Overall rating out of 5 with a short one-line verdict, e.g. '4.3/5 - well-rated, good value for the price'.",
        },
        'expert_verdict': {
            'type': 'string',
            'description': 'Any expert or blog review verdicts found, summarized in 1-2 sentences. Empty string if none found.',
        },
        'ecommerce_ratings': {
            'type': 'string',
            'description': 'Star ratings and rating counts from e-commerce sites (Amazon, Flipkart, etc).',
        },
        'pros': {'type': 'string', 'description': 'The most common pros mentioned by reviewers.'},
        'cons': {'type': 'string', 'description': 'The most common cons mentioned by reviewers.'},
    },
    'required': list(INTERNET_SUMMARY_FIELDS),
    'additionalProperties': False,
}


def openai_web_review_summary(product_title, timeout=60):
    """Web-search-backed summary of what the internet says about a product,
    as a dict with keys `INTERNET_SUMMARY_FIELDS` — deliberately excludes
    spec-sheet content. Slow (multiple search rounds) relative to the plain
    call above, so callers should cache this aggressively. Returns {} on an
    empty/malformed model response."""
    response = requests.post(
        OPENAI_RESPONSES_URL,
        headers=_openai_headers(),
        json={
            'model': OPENAI_MODEL,
            # Generous headroom — reasoning + multiple search rounds eat into
            # this budget before the actual summary gets written, and if it
            # runs out mid-answer the response comes back with no usable
            # text at all (caller just leaves the cache untouched and
            # retries next time, rather than caching something truncated).
            'max_output_tokens': 1000,
            'max_tool_calls': 5,
            'instructions': (
                'You are a product review researcher for buyers. Search the web, then fill in the '
                'structured fields from real customer reviews and ratings. Do not list specifications. '
                'Plain text only in each field — no markdown, no links, no citations.'
            ),
            'input': f'Product: {product_title}',
            'tools': [
                {
                    'type': 'web_search',
                    'search_context_size': 'medium',
                    'user_location': {'type': 'approximate', 'country': 'IN'},
                }
            ],
            'tool_choice': 'required',
            'text': {
                'format': {
                    'type': 'json_schema',
                    'name': 'product_review_summary',
                    'schema': _INTERNET_SUMMARY_SCHEMA,
                    'strict': True,
                }
            },
        },
        timeout=timeout,
    )
    response.raise_for_status()
    raw = _openai_output_text(response.json())
    if not raw:
        return {}
    try:
        parsed = json.loads(raw)
    except ValueError:
        return {}
    return {field: _strip_markdown_links(str(parsed.get(field) or '')) for field in INTERNET_SUMMARY_FIELDS}
