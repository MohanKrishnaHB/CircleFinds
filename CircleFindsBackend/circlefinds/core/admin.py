from django.contrib import admin
from .models import User, Follow, Product, Review, SeekRequest, Feedback, ContactSubmission, Report, Block, ContactHash, Like, AppConfig, ProductAiSummary, Notification, SearchKeyword, DeviceToken, NotificationSettings, PushLog

admin.site.site_header = 'CircleFinds Admin'
admin.site.site_title = 'CircleFinds Admin'
admin.site.index_title = 'Manage CircleFinds'

admin.site.register(User)
admin.site.register(Follow)
admin.site.register(Product)
admin.site.register(Review)
admin.site.register(SeekRequest)


@admin.register(SearchKeyword)
class SearchKeywordAdmin(admin.ModelAdmin):
    search_fields = ('keyword',)


@admin.register(Feedback)
class FeedbackAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'created_at')
    ordering = ('-created_at',)


@admin.register(ContactSubmission)
class ContactSubmissionAdmin(admin.ModelAdmin):
    list_display = ('id', 'name', 'email', 'created_at')
    ordering = ('-created_at',)


@admin.register(Report)
class ReportAdmin(admin.ModelAdmin):
    list_display = ('id', 'reporter', 'content_type', 'object_id', 'status', 'created_at')
    list_editable = ('status',)
    list_filter = ('content_type', 'status')
    ordering = ('-created_at',)


@admin.register(Block)
class BlockAdmin(admin.ModelAdmin):
    list_display = ('id', 'blocker', 'blocked', 'created_at')
    ordering = ('-created_at',)


@admin.register(ContactHash)
class ContactHashAdmin(admin.ModelAdmin):
    list_display = ('id', 'owner', 'phone_number_hash', 'created_at')
    ordering = ('-created_at',)


@admin.register(Like)
class LikeAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'review', 'created_at')
    ordering = ('-created_at',)


@admin.register(Notification)
class NotificationAdmin(admin.ModelAdmin):
    # Written automatically when the action happens (core/healper.py) — not
    # something an admin creates by hand, just inspects/clears.
    list_display = ('id', 'recipient', 'actor', 'type', 'read_at', 'push_state', 'push_after', 'push_skip_reason', 'created_at')
    list_filter = ('type', 'push_state', 'read_at')
    search_fields = ('recipient__user_name', 'actor__user_name')
    ordering = ('-created_at',)

    def has_add_permission(self, request):
        return False


@admin.register(AppConfig)
class AppConfigAdmin(admin.ModelAdmin):
    list_display = (
        'id',
        'min_app_opens_before_contacts_prompt',
        'min_following_before_contacts_prompt',
        'min_follows_to_continue_onboarding',
        'min_following_for_home_suggestions_below_feed',
        'min_supported_build_ios',
        'min_supported_build_android',
        'ai_summary_internet_refresh_days',
        'ai_summary_community_refresh_days',
        'updated_at',
    )

    def has_add_permission(self, request):
        return not AppConfig.objects.exists()  # singleton — one row only

    def has_delete_permission(self, request, obj=None):
        return False


@admin.register(ProductAiSummary)
class ProductAiSummaryAdmin(admin.ModelAdmin):
    # Read-only inspection — delete a row here to force both halves to
    # regenerate on next view, e.g. if a bad response ever got cached.
    list_display = ('product', 'community_generated_at', 'internet_generated_at')
    readonly_fields = (
        'product',
        'community_summary',
        'community_review_count',
        'community_generated_at',
        'internet_summary',
        'internet_generated_at',
    )

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(DeviceToken)
class DeviceTokenAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'platform', 'created_at', 'last_seen_at')
    list_filter = ('platform',)
    search_fields = ('user__user_name',)
    ordering = ('-last_seen_at',)


@admin.register(NotificationSettings)
class NotificationSettingsAdmin(admin.ModelAdmin):
    list_display = ('user', 'answers_and_requests', 'likes_and_followers', 'friends_asks', 'utc_offset_minutes', 'digest_skip_streak')
    search_fields = ('user__user_name',)


@admin.register(PushLog)
class PushLogAdmin(admin.ModelAdmin):
    list_display = ('id', 'user', 'kind', 'tier', 'body', 'devices', 'sent_at', 'opened_at')
    list_filter = ('kind', 'tier')
    search_fields = ('user__user_name',)
    ordering = ('-sent_at',)

    def has_add_permission(self, request):
        return False
