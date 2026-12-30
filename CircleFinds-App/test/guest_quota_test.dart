import 'package:circle_finds_v2/core/services/guest_quota.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const quota = GuestQuota.aiSummary;

  test('allows up to three different products, then blocks new ones', () async {
    for (final id in ['1', '2', '3']) {
      expect((await quota.check(id)).allowed, isTrue);
      await quota.record(id);
    }

    final fourth = await quota.check('4');
    expect(fourth.allowed, isFalse);
    expect(fourth.used, 3);
  });

  test('re-opening an already counted product is free', () async {
    for (final id in ['1', '2', '3']) {
      await quota.record(id);
    }
    expect(await quota.record('2'), 3);
    expect((await quota.check('2')).allowed, isTrue);
  });

  test('the AI summary and review limits are counted separately', () async {
    for (final id in ['1', '2', '3']) {
      await GuestQuota.aiSummary.record(id);
    }
    expect((await GuestQuota.reviews.check('9')).used, 0);
  });

  test('clearAll resets every count', () async {
    for (final id in ['1', '2', '3']) {
      await GuestQuota.aiSummary.record(id);
      await GuestQuota.reviews.record(id);
    }
    await GuestQuota.clearAll();
    expect((await GuestQuota.aiSummary.check('9')).used, 0);
    expect((await GuestQuota.reviews.check('9')).used, 0);
  });
}
