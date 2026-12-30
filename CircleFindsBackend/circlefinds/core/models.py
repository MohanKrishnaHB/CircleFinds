from django.db import models


class User(models.Model):
    GENDER_CHOICES = [
        ('M', 'Male'),
        ('F', 'Female'),
        ('O', 'Other'),
    ]

    # We store a minimal profile - authentication & identity comes from Firebase
    phone_number_hash = models.CharField(max_length=65, unique=True)
    user_id = models.CharField(max_length=255, unique=True)
    user_name = models.CharField(max_length=64, unique=True)
    first_name = models.CharField(max_length=64, blank=True)
    last_name = models.CharField(max_length=64, blank=True)
    # Phone dialing-code digits (e.g. "91"), used to pick the Amazon marketplace to search.
    country_code = models.CharField(max_length=8, blank=True, default='91')
    gender = models.CharField(max_length=1, choices=GENDER_CHOICES, blank=True, null=True)
    date_of_birth = models.DateField(blank=True, null=True)
    profile_photo = models.FileField(upload_to='profile_photos/', blank=True)
    is_private = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    terms_accepted_at = models.DateTimeField(null=True, blank=True)
    # Set once via /user/complete-onboarding/ the first time the app
    # determines all three onboarding steps (follow/add review/ask review)
    # are cleared. The app's root gate checks this instead of re-deriving
    # onboarding stage from live counts on every launch — otherwise a count
    # dipping back to zero later (e.g. deleting your only review) would
    # force the user back through onboarding indefinitely.
    has_completed_onboarding = models.BooleanField(default=False)

    def __str__(self):
        return f"{self.user_name}"


class Follow(models.Model):
    """
    Directed follow edge, follower -> followee.

    status='pending' only occurs when followee.is_private was True at request time
    and hasn't been accepted yet; public accounts go straight to 'accepted'.
    """
    STATUS_CHOICES = [
        ('pending', 'pending'),
        ('accepted', 'accepted'),
    ]

    follower = models.ForeignKey(User, related_name='following_links', on_delete=models.CASCADE)
    followee = models.ForeignKey(User, related_name='follower_links', on_delete=models.CASCADE)
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default='accepted')
    created_at = models.DateTimeField(auto_now_add=True)
    responded_at = models.DateTimeField(blank=True, null=True)

    class Meta:
        unique_together = ('follower', 'followee')
        constraints = [
            models.CheckConstraint(
                check=~models.Q(follower=models.F('followee')),
                name='follow_no_self_follow',
            ),
        ]

    def __str__(self):
        return f"{self.follower_id} -> {self.followee_id} ({self.status})"


class Product(models.Model):
    """
    Shared catalog entry — searchable data only (no price). Deduped across
    users so N people reviewing the same item only store it once.
    """
    SOURCE_CHOICES = [
        ('amazon', 'Amazon'),
        ('flipkart', 'Flipkart'),
        ('other', 'Other'),
    ]

    source = models.CharField(max_length=16, choices=SOURCE_CHOICES, default='other')
    # ASIN when source='amazon', Flipkart pid when 'flipkart'; blank for manually/OG-sourced products.
    external_id = models.CharField(max_length=64, blank=True, default='')
    product_title = models.TextField()
    product_description = models.TextField(blank=True, default='')
    category = models.CharField(max_length=255, blank=True, default='')
    product_link = models.URLField(max_length=2000, blank=True, default='')
    product_photo = models.FileField(upload_to='product_photos/', blank=True)
    # Across every review on CircleFinds (private accounts included — only
    # the aggregate is exposed). Kept current by core.signals on each review
    # save/delete; null while there are no reviews.
    average_rating = models.FloatField(null=True, blank=True)
    review_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    last_updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=['source', 'external_id'],
                condition=~models.Q(external_id=''),
                name='unique_product_source_external_id',
            ),
        ]

    def __str__(self):
        return self.product_title


class Review(models.Model):
    """A single user's rating + review text for a shared Product. A row with
    no rating is an "I use this" mark — the user owns/uses the product but
    hasn't reviewed it; it shows on their list like a review, without stars."""
    user = models.ForeignKey(User, related_name='reviews', on_delete=models.CASCADE)
    product = models.ForeignKey(Product, related_name='reviews', on_delete=models.CASCADE)
    rating = models.FloatField(null=True, blank=True)
    review_text = models.TextField(blank=True, default='')
    # A referral/affiliate link or coupon code for this product/brand,
    # optionally pasted by the reviewer — which one it is, is inferred from
    # its shape (starts with http(s)://) rather than stored separately.
    referral_info = models.CharField(max_length=500, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    last_updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        unique_together = ('user', 'product')

    def __str__(self):
        return f"{self.user_id} -> {self.product_id} ({self.rating})"


class ProductAiSummary(models.Model):
    """Cached AI Summary tab content for a Product — shared across every
    viewer (not per-user): `community_summary` covers CircleFinds' own
    reviews in aggregate, and `internet_summary` covers the open web.

    Each half refreshes independently and only when actually stale — see
    core/healper.py's `get_product_ai_summary` — specifically to avoid
    calling OpenAI on every tab open.
    """

    product = models.OneToOneField(Product, related_name='ai_summary', on_delete=models.CASCADE)

    community_summary = models.TextField(blank=True, default='')
    # Review count at last generation — a changed count means new reviews
    # arrived since, so the summary is due for a refresh.
    community_review_count = models.PositiveIntegerField(default=0)
    community_generated_at = models.DateTimeField(null=True, blank=True)

    # Review sentiment on the open web doesn't track CircleFinds' own review
    # count at all — this half is purely time-based (see AppConfig). A dict
    # keyed by core.integrations.INTERNET_SUMMARY_FIELDS (overall_rating,
    # expert_verdict, ecommerce_ratings, pros, cons) — structured so the app
    # can render/order/style each piece independently instead of parsing
    # one free-text blob.
    internet_summary = models.JSONField(default=dict, blank=True)
    internet_generated_at = models.DateTimeField(null=True, blank=True)

    def __str__(self):
        return f"AI summary for product {self.product_id}"


class SeekRequest(models.Model):
    """
    A user's search that found no local (following/public) results, logged
    for matching/resolution — and optionally surfaced to followers if the
    user explicitly opts in via 'Ask for Review'.
    """
    STATUS_CHOICES = [('open', 'open'), ('resolved', 'resolved'), ('dismissed', 'dismissed')]

    user = models.ForeignKey(User, related_name='seek_requests', on_delete=models.CASCADE)
    query_text = models.CharField(max_length=255)
    normalized_query = models.CharField(max_length=255)
    matched_product = models.ForeignKey(
        Product, related_name='seek_requests', null=True, blank=True, on_delete=models.SET_NULL
    )
    has_local_results = models.BooleanField(default=False)
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default='open')
    search_count = models.PositiveIntegerField(default=1)
    asked_publicly = models.BooleanField(default=False)
    asked_at = models.DateTimeField(blank=True, null=True)
    added_during_onboarding = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    last_seen_at = models.DateTimeField(auto_now=True)
    resolved_at = models.DateTimeField(blank=True, null=True)
    resolved_by_review = models.ForeignKey(
        Review, related_name='resolved_seeks', null=True, blank=True, on_delete=models.SET_NULL
    )

    class Meta:
        indexes = [
            models.Index(fields=['user', 'normalized_query']),
            models.Index(fields=['normalized_query', 'status']),
            models.Index(fields=['status', 'has_local_results', 'created_at']),
        ]

    def __str__(self):
        return f"{self.user_id}: {self.query_text} ({self.status})"


class Feedback(models.Model):
    """In-app feedback from a logged-in user, submitted via Profile > Send Feedback."""
    user = models.ForeignKey(User, related_name='feedback_submissions', on_delete=models.CASCADE)
    message = models.TextField()
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"Feedback from {self.user_id} at {self.created_at:%Y-%m-%d}"


class ContactSubmission(models.Model):
    """Anonymous 'Contact Us' submission from the marketing website."""
    name = models.CharField(max_length=120)
    email = models.EmailField()
    message = models.TextField()
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"{self.name} <{self.email}> at {self.created_at:%Y-%m-%d}"


class Report(models.Model):
    """A user flagging objectionable content or another user for moderation review."""
    CONTENT_TYPE_CHOICES = [
        ('review', 'Review'),
        ('seek_request', 'Seek Request'),
        ('user', 'User'),
    ]
    STATUS_CHOICES = [('open', 'open'), ('actioned', 'actioned'), ('dismissed', 'dismissed')]

    reporter = models.ForeignKey(User, related_name='reports_filed', on_delete=models.CASCADE)
    content_type = models.CharField(max_length=16, choices=CONTENT_TYPE_CHOICES)
    object_id = models.PositiveIntegerField()
    reason = models.TextField(blank=True, default='')
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default='open')
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"{self.reporter_id} reported {self.content_type}:{self.object_id} ({self.status})"


class Block(models.Model):
    """Directed block edge, blocker -> blocked. Hides the blocked user's content and severs any follow ties."""
    blocker = models.ForeignKey(User, related_name='blocking', on_delete=models.CASCADE)
    blocked = models.ForeignKey(User, related_name='blocked_by', on_delete=models.CASCADE)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        unique_together = ('blocker', 'blocked')
        constraints = [
            models.CheckConstraint(
                check=~models.Q(blocker=models.F('blocked')),
                name='block_no_self_block',
            ),
        ]

    def __str__(self):
        return f"{self.blocker_id} blocked {self.blocked_id}"


class ContactHash(models.Model):
    """
    One hashed phone number from a user's synced device contacts — never the
    raw number, which is hashed on-device before it ever reaches the backend.
    Used only to match against other users' User.phone_number_hash to power
    "people you may know" suggestions.
    """
    owner = models.ForeignKey(User, related_name='contact_hashes', on_delete=models.CASCADE)
    phone_number_hash = models.CharField(max_length=65)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        unique_together = ('owner', 'phone_number_hash')
        indexes = [
            models.Index(fields=['phone_number_hash']),
        ]

    def __str__(self):
        return f"{self.owner_id}: {self.phone_number_hash}"


class SearchKeyword(models.Model):
    """
    A search-box completion harvested from Amazon autocomplete (see
    integrations.amazon_autocomplete_keywords). Stored lowercased so the
    unique constraint also dedupes case variants. Kept so suggestions can be
    served locally rather than relying on SerpAPI for every keystroke.
    """
    keyword = models.CharField(max_length=255, unique=True)

    def __str__(self):
        return self.keyword


class Like(models.Model):
    """A user liking another review. One like per (user, review)."""
    user = models.ForeignKey(User, related_name='review_likes', on_delete=models.CASCADE)
    review = models.ForeignKey(Review, related_name='likes', on_delete=models.CASCADE)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        unique_together = ('user', 'review')

    def __str__(self):
        return f"{self.user_id} likes review {self.review_id}"


class Notification(models.Model):
    """One row per in-app notification, also the push queue: every row
    lands in the /notifications/ list, and `push_state`/`push_after` say
    whether and when a push goes out for it (core/push.py). Rows are
    written at the moment the triggering action happens, not derived live,
    so read-state is durable."""
    TYPE_CHOICES = [
        ('review_added', 'Review added'),
        ('ask_posted', 'Ask posted'),
        ('ask_answered', 'Ask answered'),
        ('follow_request', 'Follow request'),
        ('follow_accepted', 'Follow request accepted'),
        ('new_follower', 'New follower'),
        ('review_liked', 'Review liked'),
    ]
    PUSH_STATE_CHOICES = [
        ('none', 'No push'),
        ('pending', 'Pending'),
        ('sending', 'Sending'),
        ('sent', 'Sent'),
        ('merged', 'Merged into another push'),
        ('skipped', 'Skipped'),
    ]
    recipient = models.ForeignKey(User, related_name='notifications', on_delete=models.CASCADE)
    actor = models.ForeignKey(User, related_name='notifications_caused', on_delete=models.CASCADE)
    type = models.CharField(max_length=20, choices=TYPE_CHOICES)
    review = models.ForeignKey(Review, null=True, blank=True, on_delete=models.CASCADE)
    seek_request = models.ForeignKey(SeekRequest, null=True, blank=True, on_delete=models.CASCADE)
    created_at = models.DateTimeField(auto_now_add=True)
    read_at = models.DateTimeField(null=True, blank=True)

    push_state = models.CharField(max_length=10, choices=PUSH_STATE_CHOICES, default='none')
    # Pending rows sharing a recipient and group go out as one push (merged
    # likes, the followers batch, the friends' asks digest).
    push_group = models.CharField(max_length=64, blank=True, default='')
    push_after = models.DateTimeField(null=True, blank=True)
    pushed_at = models.DateTimeField(null=True, blank=True)
    push_skip_reason = models.CharField(max_length=32, blank=True, default='')

    class Meta:
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['recipient', '-created_at']),
            models.Index(fields=['push_state', 'push_after']),
        ]

    def __str__(self):
        return f"{self.type} for {self.recipient_id} by {self.actor_id}"


class DeviceToken(models.Model):
    """An FCM registration token for one install of the app. A token moves
    to whoever signed in on that device last."""
    PLATFORM_CHOICES = [('ios', 'iOS'), ('android', 'Android')]
    user = models.ForeignKey(User, related_name='device_tokens', on_delete=models.CASCADE)
    token = models.CharField(max_length=512, unique=True)
    platform = models.CharField(max_length=10, choices=PLATFORM_CHOICES, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    last_seen_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f"{self.platform} token for {self.user_id}"


class NotificationSettings(models.Model):
    """A user's three push switches (one per tier, all on by default) plus
    the per-user state the push rules need. Created lazily — see
    `NotificationSettings.for_user`."""
    user = models.OneToOneField(User, related_name='notification_settings', on_delete=models.CASCADE)
    # Tier 1: someone answered you, or something needs your action.
    answers_and_requests = models.BooleanField(default=True)
    # Tier 2: likes and new followers.
    likes_and_followers = models.BooleanField(default=True)
    # Tier 3: friends' asks.
    friends_asks = models.BooleanField(default=True)

    # Minutes east of UTC, reported by the app on each launch — for quiet
    # hours, the evening digest and "per day" caps. Null until first report
    # (treated as UTC).
    utc_offset_minutes = models.IntegerField(null=True, blank=True)

    # Digests sent in a row without being opened; at the admin-set
    # threshold the digest drops to weekly until one is opened again.
    digest_skip_streak = models.PositiveIntegerField(default=0)
    last_digest_at = models.DateTimeField(null=True, blank=True)

    @classmethod
    def for_user(cls, user):
        obj, _ = cls.objects.get_or_create(user=user)
        return obj

    def __str__(self):
        return f"Notification settings for {self.user_id}"


class PushLog(models.Model):
    """One push actually sent — the record the daily caps, the per-friend
    limit and the digest back-off count against."""
    KIND_CHOICES = [
        ('ask_answered', 'Ask answered'),
        ('follow_request', 'Follow request'),
        ('follow_accepted', 'Follow request accepted'),
        ('likes', 'Likes'),
        ('followers', 'New followers'),
        ('can_help', 'Friend asks about something you reviewed'),
        ('digest', "Friends' asks digest"),
        ('test', 'Admin test'),
    ]
    user = models.ForeignKey(User, related_name='push_logs', on_delete=models.CASCADE)
    kind = models.CharField(max_length=20, choices=KIND_CHOICES)
    tier = models.PositiveSmallIntegerField()
    group = models.CharField(max_length=64, blank=True, default='')
    # The friend a 'can_help' push was about, for its once-a-week limit.
    about_user = models.ForeignKey(User, null=True, blank=True, related_name='+', on_delete=models.SET_NULL)
    title = models.CharField(max_length=255, blank=True, default='')
    body = models.TextField(blank=True, default='')
    devices = models.PositiveSmallIntegerField(default=0)
    sent_at = models.DateTimeField(auto_now_add=True)
    opened_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        indexes = [models.Index(fields=['user', 'sent_at'])]

    def __str__(self):
        return f"{self.kind} push to {self.user_id} at {self.sent_at:%Y-%m-%d %H:%M}"


class JobLease(models.Model):
    """Lets exactly one gunicorn worker run a periodic job at a time —
    whoever moves `locked_until` forward first holds it."""
    name = models.CharField(max_length=64, primary_key=True)
    locked_until = models.DateTimeField()
    last_run_at = models.DateTimeField(null=True, blank=True)


class AppConfig(models.Model):
    """Singleton row of app-wide tunable thresholds, editable via Django
    admin with no deploy required. Always read via `AppConfig.load()`."""
    min_app_opens_before_contacts_prompt = models.PositiveIntegerField(default=3)
    min_following_before_contacts_prompt = models.PositiveIntegerField(default=5)

    # Onboarding's Follow Suggestions step: how many people a new user must
    # follow (or send a request to) before "Next" unlocks. Default (2)
    # matches the app's previous hardcoded value.
    min_follows_to_continue_onboarding = models.PositiveIntegerField(default=2)

    # Home's "People you may know" section sits at the very top of the feed
    # while a user follows fewer than this many people; at/above it, it
    # moves down past a few rows of products. Default (5) matches the app's
    # previous hardcoded value.
    min_following_for_home_suggestions_below_feed = models.PositiveIntegerField(default=5)

    # Forced-update gate: the lowest build number (pubspec.yaml's `+N`,
    # i.e. Android versionCode / iOS CFBundleVersion) still allowed to run
    # without being blocked by an "Update Required" screen. Defaults to 0
    # (below any real build number) so the gate stays inert until an admin
    # raises it *after* confirming the target build has cleared review and
    # is actually live on both stores — raising it too early would lock
    # everyone out of an app version nobody can download yet.
    min_supported_build_ios = models.PositiveIntegerField(default=0)
    min_supported_build_android = models.PositiveIntegerField(default=0)

    # Product AI Summary's "internet" half (web-search-backed, the slow and
    # costly OpenAI call) is generated once and never auto-refreshed; this
    # many days after it was generated, the app offers a manual refresh
    # button on that card — raise it to spend less, lower it for fresher
    # web sentiment.
    ai_summary_internet_refresh_days = models.PositiveIntegerField(default=14)

    # The "CircleFinds reviews" half auto-refreshes whenever the review
    # count changes (see core/healper.py), independent of age — this field
    # only controls when the app's manual refresh button appears on that
    # card (e.g. "it's been a week, let me refresh even though no one's
    # reviewed it since"). Kept separate from the internet threshold above
    # since the right cadence for each differs a lot in practice.
    ai_summary_community_refresh_days = models.PositiveIntegerField(default=7)

    # ---- Push notifications (rules: core/push.py) ----
    # Master switch. While off, notifications still land in the in-app list
    # but no pushes go out — and nothing queues up to flood out on resume.
    push_enabled = models.BooleanField(default=True)
    # Per-tier pauses, same effect as the master switch for one tier.
    push_tier1_enabled = models.BooleanField(default=True)
    push_tier2_enabled = models.BooleanField(default=True)
    push_tier3_enabled = models.BooleanField(default=True)
    # Hours (0-23) in the user's local time. Everything, Tier 1 included,
    # is held through quiet hours and delivered when they end.
    quiet_hours_start = models.PositiveSmallIntegerField(default=22)
    quiet_hours_end = models.PositiveSmallIntegerField(default=8)
    # Tier 2 and Tier 3 pushes per user per local day, together.
    push_daily_cap_tier23 = models.PositiveSmallIntegerField(default=4)
    like_pushes_per_day = models.PositiveSmallIntegerField(default=3)
    # Later likes on a review within this many hours of its last like push
    # merge into one push at the end of the window.
    like_merge_hours = models.PositiveSmallIntegerField(default=6)
    # Local hour for the daily friends' asks digest and new-followers batch.
    evening_push_hour = models.PositiveSmallIntegerField(default=19)
    # Unopened digests in a row before the digest drops to weekly.
    digest_skips_before_weekly = models.PositiveSmallIntegerField(default=3)
    # "A friend asks about something you reviewed": per-friend limit.
    can_help_per_friend_days = models.PositiveSmallIntegerField(default=7)
    # App side: after the user says No to "get notified?", don't ask again
    # for this many days.
    notification_prompt_cooldown_days = models.PositiveSmallIntegerField(default=7)

    updated_at = models.DateTimeField(auto_now=True)

    @classmethod
    def load(cls):
        obj, _ = cls.objects.get_or_create(pk=1)
        return obj

    def __str__(self):
        return 'App config'
