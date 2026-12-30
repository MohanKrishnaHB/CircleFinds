import 'package:flutter_test/flutter_test.dart';
import 'package:circle_finds_v2/core/services/contact_sync_service.dart';

void main() {
  // Ground truth computed independently in Python with the backend's own
  // hash_value(): hashlib.md5(s.encode('utf-8')).hexdigest(). If this ever
  // fails, contact matching is silently broken end-to-end — normalization
  // drifted from what the backend hashed at registration.
  const service = ContactSyncService();

  test('hash of an already-E.164 number matches the backend hash_value() output', () {
    expect(
      service.hashForNumber('+919876543210', '91'),
      '5f59bb3660d176ca863cd81bb2f7935e',
    );
    expect(
      service.hashForNumber('+14155552671', '1'),
      '5f3dc435b066eb405694254b63e44224',
    );
  });

  test('a device-formatted number with punctuation normalizes the same as the raw E.164 form', () {
    expect(
      service.hashForNumber('+91 98765 43210', '91'),
      '5f59bb3660d176ca863cd81bb2f7935e',
    );
    expect(
      service.hashForNumber('+1 (415) 555-2671', '1'),
      '5f3dc435b066eb405694254b63e44224',
    );
  });

  test('a number missing a country code gets the viewer\'s own prepended', () {
    expect(
      service.hashForNumber('9876543210', '91'),
      '5f59bb3660d176ca863cd81bb2f7935e',
    );
    expect(
      service.hashForNumber('(415) 555-2671', '1'),
      '5f3dc435b066eb405694254b63e44224',
    );
  });

  test('rejects obviously-not-a-phone-number input', () {
    expect(service.hashForNumber('', '91'), isNull);
    expect(service.hashForNumber('123', '91'), isNull); // too short even with country code
    expect(service.hashForNumber('12345678901234567890', '91'), isNull); // too long
  });
}
