import re

from rest_framework import serializers
from .models import User

USERNAME_PATTERN = re.compile(r'^[a-zA-Z][a-zA-Z0-9_-]{2,29}$')
USERNAME_FORMAT_HINT = (
    '3-30 characters, starting with a letter, using only letters, numbers, underscores, and hyphens.'
)


class UserSerializer(serializers.ModelSerializer):
    # Make profile_photo optional
    profile_photo = serializers.ImageField(required=False, allow_null=True, allow_empty_file=True)
    user_name = serializers.CharField(required=False, allow_blank=True, max_length=64)

    class Meta:
        model = User
        fields = [
            'id',
            'user_id',
            'phone_number_hash',
            'user_name',
            'first_name',
            'last_name',
            'country_code',
            'gender',
            'date_of_birth',
            'profile_photo',
            'is_private',
            'created_at',
            'has_completed_onboarding',
        ]
        read_only_fields = ['created_at', 'id', 'has_completed_onboarding']

    def validate_user_name(self, value):
        """Ensure username is well-formed and unique (case-insensitive)."""
        if not value:
            return value
        if not USERNAME_PATTERN.match(value):
            raise serializers.ValidationError(f"Invalid username. Must be {USERNAME_FORMAT_HINT}")
        user_id = self.instance.user_id if self.instance else None
        qs = User.objects.filter(user_name__iexact=value)
        if user_id:
            qs = qs.exclude(user_id=user_id)
        if qs.exists():
            raise serializers.ValidationError("This username is already taken.")
        return value

    def validate_gender(self, value):
        """Optional: enforce limited choices when provided."""
        if not value:
            return value
        allowed_values = ['M', 'F', 'O']
        if value not in allowed_values:
            raise serializers.ValidationError(
                f"Invalid gender. Must be one of: {', '.join(allowed_values)}"
            )
        return value

    def create(self, validated_data):
        if not validated_data.get('user_name'):
            phone_hash = validated_data.get('phone_number_hash', '')
            user_id = validated_data.get('user_id', '')
            validated_data['user_name'] = f"{phone_hash}{user_id}"[:64]
        return super().create(validated_data)
