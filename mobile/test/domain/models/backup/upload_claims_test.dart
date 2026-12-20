import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/backup/upload_claims.model.dart';

void main() {
  test('an asset handed to the background queue is never uploaded in-process', () {
    final claims = UploadClaims();

    expect(claims.claimHandOff('a'), isTrue);
    expect(claims.claimInProcess('a'), isFalse);
  });

  test('an asset uploading in-process is never handed to the background queue', () {
    final claims = UploadClaims();

    expect(claims.claimInProcess('a'), isTrue);
    expect(claims.claimHandOff('a'), isFalse);
  });

  test('an asset already queued is not queued twice', () {
    final claims = UploadClaims()..syncHandedOff(['a']);

    expect(claims.claimHandOff('a'), isFalse);
    expect(claims.isHandedOff('a'), isTrue);
  });

  test('a released hand-off can be uploaded in-process', () {
    final claims = UploadClaims();
    claims.claimHandOff('a');

    claims.releaseHandOff('a');

    expect(claims.claimInProcess('a'), isTrue);
  });

  test('a new foreground run forgets in-process claims but keeps hand-offs', () {
    final claims = UploadClaims();
    claims.claimInProcess('a');
    claims.claimHandOff('b');

    claims.resetInProcess();

    expect(claims.claimHandOff('a'), isTrue);
    expect(claims.claimInProcess('b'), isFalse);
  });

  test('clearing forgets every hand-off', () {
    final claims = UploadClaims();
    claims.claimHandOff('a');

    claims.clear();

    expect(claims.claimInProcess('a'), isTrue);
  });
}
