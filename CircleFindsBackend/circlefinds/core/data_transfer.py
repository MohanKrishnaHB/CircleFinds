"""
Full-database export/import for moving CircleFinds to a new database.

Built on Django's serialization framework (what dumpdata/loaddata use), so
every row keeps its original primary key and every foreign key keeps
pointing at the same id. Timestamps (auto_now/auto_now_add) are preserved
because deserialized objects are saved in raw mode.

File fields (profile/product photos) are exported as their blob paths; the
blobs themselves stay in Azure storage and don't need copying as long as the
new deployment points at the same storage container.
"""
import datetime

from django.apps import apps
from django.core import serializers
from django.core.serializers.json import DjangoJSONEncoder
from django.core.management.color import no_style
from django.db import DEFAULT_DB_ALIAS, connections, transaction
from django.db.migrations.recorder import MigrationRecorder
from django.utils import timezone

EXPORT_FORMAT = 'circlefinds-export'
EXPORT_VERSION = 1

# Apps whose migration state must match between source and target. auth is
# included because admin (staff) accounts are exported too.
TRACKED_APPS = ('core', 'auth')


class DataImportError(Exception):
    pass


class ExportJSONEncoder(DjangoJSONEncoder):
    """DjangoJSONEncoder (and so dumpdata) truncates datetimes to
    milliseconds; keep full microseconds so timestamps come back exact."""

    def default(self, o):
        if isinstance(o, (datetime.datetime, datetime.time)):
            return o.isoformat()
        return super().default(o)


def exported_models():
    """Every core model plus Django admin accounts/groups. Sessions, admin
    log entries, permissions and content types are left out: the last two
    are recreated by `migrate` on the target and referenced by natural key."""
    return [
        apps.get_model('auth', 'Group'),
        apps.get_model('auth', 'User'),
        *apps.get_app_config('core').get_models(),
    ]


def _latest_migrations(connection):
    applied = MigrationRecorder(connection).applied_migrations()
    latest = {}
    for app_label, name in applied:
        if app_label in TRACKED_APPS and name > latest.get(app_label, ''):
            latest[app_label] = name
    return latest


def export_data(using=DEFAULT_DB_ALIAS):
    objects = []
    counts = {}
    for model in exported_models():
        queryset = model._base_manager.using(using).order_by(model._meta.pk.name)
        serialized = serializers.serialize(
            'python', queryset, use_natural_foreign_keys=True,
        )
        counts[model._meta.label_lower] = len(serialized)
        objects.extend(serialized)

    return {
        'format': EXPORT_FORMAT,
        'version': EXPORT_VERSION,
        'exported_at': timezone.now().isoformat(),
        'migrations': _latest_migrations(connections[using]),
        'counts': counts,
        'objects': objects,
    }


def _existing_counts(models, using):
    return {
        model._meta.label_lower: model._base_manager.using(using).count()
        for model in models
    }


def import_data(payload, replace=False, using=DEFAULT_DB_ALIAS):
    """Loads an export_data() payload into this database in one transaction.
    Refuses to merge into a database that already has rows unless `replace`
    is set, in which case those rows are deleted first."""
    if not isinstance(payload, dict) or payload.get('format') != EXPORT_FORMAT:
        raise DataImportError('Not a CircleFinds export file')
    if payload.get('version') != EXPORT_VERSION:
        raise DataImportError(f"Unsupported export version {payload.get('version')!r}")

    connection = connections[using]
    target_migrations = _latest_migrations(connection)
    if payload.get('migrations') != target_migrations:
        raise DataImportError(
            'Migration state differs between source and target; run `migrate` '
            f"so they match. source={payload.get('migrations')} target={target_migrations}"
        )

    models = exported_models()
    non_empty = {label: n for label, n in _existing_counts(models, using).items() if n}
    if non_empty and not replace:
        raise DataImportError(
            f'Target database already has data {non_empty}; pass replace=true to wipe it first'
        )

    with transaction.atomic(using=using):
        if non_empty:
            # Reverse order so dependents go before the rows they point at.
            for model in reversed(models):
                model._base_manager.using(using).all().delete()

        # FK checks are deferred to the end so load order and circular
        # references (e.g. SeekRequest <-> Review) don't matter.
        with connection.constraint_checks_disabled():
            for deserialized in serializers.deserialize(
                'python', payload.get('objects', []), using=using,
            ):
                deserialized.save(using=using)
        connection.check_constraints(
            table_names=[model._meta.db_table for model in models],
        )

        # Rows were inserted with explicit ids, so on PostgreSQL the id
        # sequences still sit at 1 and the next normal insert would collide.
        sequence_sql = connection.ops.sequence_reset_sql(no_style(), models)
        if sequence_sql:
            with connection.cursor() as cursor:
                for sql in sequence_sql:
                    cursor.execute(sql)

    imported = _existing_counts(models, using)
    expected = payload.get('counts') or {}
    return {
        'imported': imported,
        'mismatched': {
            label: {'expected': n, 'imported': imported.get(label)}
            for label, n in expected.items() if imported.get(label) != n
        },
    }
