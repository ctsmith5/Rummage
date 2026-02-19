import 'dart:io' show Platform;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_client.dart';

/// Must be top-level for background message handling.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // No-op for now — Firebase is already initialized by the time this runs
  // because FlutterFire initializes in the background isolate automatically.
  debugPrint('FCM background message: ${message.messageId}');
}

class NotificationService extends ChangeNotifier {
  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  String? _token;
  String? get token => _token;

  static const _channelId = 'rummage_default';
  static const _channelName = 'Rummage Notifications';

  /// Call once from main() after Firebase.initializeApp().
  Future<void> initialize() async {
    // Register the background handler early.
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // Set up local notifications (for foreground display).
    await _initLocalNotifications();

    // Request permission (shows OS dialog on first call).
    await _requestPermission();

    // Fetch initial FCM token.
    await _fetchToken();

    // Listen for token refresh.
    _messaging.onTokenRefresh.listen((newToken) {
      _token = newToken;
      debugPrint('FCM Token refreshed: $newToken');
      _sendTokenToBackend(newToken);
      notifyListeners();
    });

    // Handle foreground messages.
    FirebaseMessaging.onMessage.listen(_showForegroundNotification);

    // Handle notification taps when app is in background.
    FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

    // Handle notification tap that launched the app from terminated state.
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationTap(initialMessage);
    }
  }

  Future<void> _initLocalNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _localNotifications.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        debugPrint('Local notification tapped: ${response.payload}');
      },
    );

    // Create the Android notification channel.
    const channel = AndroidNotificationChannel(
      _channelId,
      _channelName,
      importance: Importance.high,
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  Future<void> _requestPermission() async {
    final settings = await _messaging.requestPermission();
    debugPrint(
        'FCM permission status: ${settings.authorizationStatus}');
  }

  Future<void> _fetchToken() async {
    try {
      // On iOS, wait for APNs token before requesting FCM token.
      if (Platform.isIOS) {
        final apnsToken = await _messaging.getAPNSToken();
        if (apnsToken == null) {
          debugPrint('APNs token not yet available — skipping FCM token fetch');
          return;
        }
      }

      final token = await _messaging.getToken();
      if (token != null) {
        _token = token;
        debugPrint('FCM Token: $token');
        await _sendTokenToBackend(token);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Failed to fetch FCM token: $e');
    }
  }

  Future<void> _sendTokenToBackend(String token) async {
    try {
      await ApiClient.post('/profile/device-token', body: {
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
      });
      debugPrint('FCM token sent to backend');
    } catch (e) {
      // Expected to fail until the backend endpoint exists.
      debugPrint('Failed to send FCM token to backend: $e');
    }
  }

  void _showForegroundNotification(RemoteMessage message) {
    final notification = message.notification;
    if (notification == null) return;

    _localNotifications.show(
      notification.hashCode,
      notification.title,
      notification.body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: message.data.toString(),
    );
  }

  void _handleNotificationTap(RemoteMessage message) {
    debugPrint('Notification tapped: ${message.data}');
    // Navigation based on message data will be implemented
    // when specific notification types are added.
  }

  /// Clear the FCM token. Call before logout.
  Future<void> clearToken() async {
    try {
      await _messaging.deleteToken();
      _token = null;
      notifyListeners();
      debugPrint('FCM token cleared');
    } catch (e) {
      debugPrint('Failed to clear FCM token: $e');
    }
  }
}
