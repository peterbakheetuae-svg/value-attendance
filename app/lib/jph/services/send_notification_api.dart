import 'api_service.dart';
import 'package:jph_real_estate_hr/core/dev_log.dart';

class NotificationApi {
  /// إرسال إشعار جديد
  static Future<Map<String, dynamic>> sendNotification({
    required String senderId,
    required String senderName,
    required List<String> recipients,
    required String category,
    required String title,
    required String content,
  }) async {
    try {
      devLog('📤 إرسال إشعار جديد:');
      devLog('  المرسل: $senderName ($senderId)');
      devLog('  الفئة: $category');
      devLog('  المستلمين: ${recipients.length}');
      devLog('  العنوان: $title');

      final data = {
        "action": "sendNotification",
        "senderId": senderId,
        "senderName": senderName,
        "recipients": recipients,
        "category": category,
        "title": title,
        "content": content,
      };

      return await ApiService.post(data);
    } catch (e) {
      devLog('❌ خطأ في إرسال الإشعار: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  /// جلب الإشعارات المرسلة من قبل مستخدم
  static Future<Map<String, dynamic>> getSentNotifications(String senderId) async {
    try {
      devLog('📤 جلب الإشعارات المرسلة للمستخدم: $senderId');

      final result = await ApiService.post({
        "action": "getSentNotifications",
        "senderId": senderId,
      });

      devLog('📊 استجابة جلب الإشعارات المرسلة: ${result.toString()}');

      if (result["success"] == true) {
        return {
          "success": true,
          "notifications": result["notifications"] ?? [],
          "count": result["count"] ?? 0,
          "message": result["message"] ?? "تم جلب البيانات بنجاح",
        };
      } else {
        return {
          "success": result["success"] ?? false,
          "message": result["message"] ?? "حدث خطأ في جلب البيانات",
          "notifications": [],
          "count": 0,
        };
      }
    } catch (e) {
      devLog('❌ خطأ في جلب الإشعارات المرسلة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e",
        "notifications": [],
        "count": 0,
      };
    }
  }

  /// جلب إشعارات مستلمة لمستخدم
  static Future<Map<String, dynamic>> getReceivedNotifications(String userId) async {
    try {
      devLog('📤 جلب الإشعارات المستلمة للمستخدم: $userId');

      final result = await ApiService.post({
        "action": "getReceivedNotifications",
        "userId": userId,
      });

      devLog('📊 استجابة جلب الإشعارات المستلمة: ${result.toString()}');

      if (result["success"] == true) {
        return {
          "success": true,
          "notifications": result["notifications"] ?? [],
          "count": result["count"] ?? 0,
          "message": result["message"] ?? "تم جلب البيانات بنجاح",
        };
      } else {
        return {
          "success": result["success"] ?? false,
          "message": result["message"] ?? "حدث خطأ في جلب البيانات",
          "notifications": [],
          "count": 0,
        };
      }
    } catch (e) {
      devLog('❌ خطأ في جلب الإشعارات المستلمة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e",
        "notifications": [],
        "count": 0,
      };
    }
  }

  /// تعليم إشعار كمقروء
  static Future<Map<String, dynamic>> markAsRead(String notificationId, String userId) async {
    try {
      devLog('✅ تعليم إشعار كمقروء: $notificationId');
      return await ApiService.post({
        "action": "markNotificationAsRead",
        "notificationId": notificationId,
        "userId": userId,
      });
    } catch (e) {
      devLog('❌ خطأ في تعليم الإشعار كمقروء: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  /// حذف إشعار
  static Future<Map<String, dynamic>> deleteNotification(String notificationId, String userId) async {
    try {
      devLog('🗑️ حذف إشعار: $notificationId');
      return await ApiService.post({
        "action": "deleteNotification",
        "notificationId": notificationId,
        "userId": userId,
      });
    } catch (e) {
      devLog('❌ خطأ في حذف الإشعار: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }
}