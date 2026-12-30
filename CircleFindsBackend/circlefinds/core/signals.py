from django.db.models.signals import post_delete, post_save
from django.dispatch import receiver

from .healper import refresh_product_rating
from .models import Review


# Signals rather than calls in the review views, so reviews removed by a
# cascade (account deletion) also update the product's rating.
@receiver(post_save, sender=Review)
@receiver(post_delete, sender=Review)
def update_product_rating(sender, instance, **kwargs):
    # Raw saves come from fixture/data imports, which carry the product's
    # stored rating already.
    if kwargs.get('raw'):
        return
    refresh_product_rating(instance.product_id)
