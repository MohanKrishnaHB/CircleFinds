import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Default [FirebaseOptions] for use with your Firebase apps.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions have not been configured for web - '
        'you can reconfigure this by running the FlutterFire CLI again.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDEkNY4QUKp0ogtt5zVjihJyGZMj47v4ew',
    appId: '1:1017548264843:android:fd1e6095f242795e2c0b8e',
    messagingSenderId: '1017548264843',
    projectId: 'circle-finds-x4rbcb',
    storageBucket: 'circle-finds-x4rbcb.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCYEktKcYAoa6dg0fe0pHdLQAs28qLi0F4',
    appId: '1:1017548264843:ios:ffa568bb2cc2d9252c0b8e',
    messagingSenderId: '1017548264843',
    projectId: 'circle-finds-x4rbcb',
    storageBucket: 'circle-finds-x4rbcb.firebasestorage.app',
    iosBundleId: 'com.circlefinds.com.app',
  );
}
