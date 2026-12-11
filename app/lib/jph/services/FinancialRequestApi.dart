// lib/services/financial_request_api.dart
import 'dart:convert';
import './api_service.dart';
import 'package:jph_real_estate_hr/core/dev_log.dart';

class FinancialRequestApi {
  static Future<Map<String, dynamic>> getAllFinancialRequests() async {
    try {
      devLog('📡 جلب جميع الطلبات المالية...');

      // استخدام ApiService.post مباشرة
      final response = await ApiService.post({
        'action': 'getAllFinancialRequests',
      });

      devLog('📊 استجابة السرفر: ${response.toString()}');

      // تأكد من أن response هو Map<String, dynamic>
      if (response is Map<String, dynamic>) {
        if (response["success"] == true) {
          devLog('✅ تم جلب البيانات بنجاح');
          return response;
        } else {
          devLog('❌ فشل في جلب البيانات: ${response["message"]}');
          return {
            "success": false,
            "message": response["message"] ?? "فشل في جلب البيانات",
            "requests": [],
            "stats": {
              'total': 0,
              'confirmed': 0,
              'pending': 0,
              'rejected': 0,
              'cancelled': 0,
              'totalAmount': 0.0,
            },
            "count": 0
          };
        }
      } else {
        devLog('❌ استجابة غير صالحة: $response');
        return {
          "success": false,
          "message": "استجابة غير صالحة من الخادم",
          "requests": [],
          "stats": {
            'total': 0,
            'confirmed': 0,
            'pending': 0,
            'rejected': 0,
            'cancelled': 0,
            'totalAmount': 0.0,
          },
          "count": 0
        };
      }
    } catch (e) {
      devLog('❌ خطأ في getAllFinancialRequests: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e",
        "requests": [],
        "stats": {
          'total': 0,
          'confirmed': 0,
          'pending': 0,
          'rejected': 0,
          'cancelled': 0,
          'totalAmount': 0.0,
        },
        "count": 0
      };
    }
  }

  static Future<Map<String, dynamic>> approveLoanRequest(String requestId, String uid) async {
    try {
      devLog('✅ محاولة الموافقة على الطلب المالي: $requestId');

      // ترميز requestId للتأكد من سلامة النقل
      final encodedId = Uri.encodeComponent(requestId);

      final response = await ApiService.post({
        'action': 'approve_loan_request',
        'request_id': encodedId,
        'uid': uid,
      });

      devLog('📊 استجابة الموافقة: ${response.toString()}');

      if (response is Map<String, dynamic>) {
        return response;
      } else {
        return {
          "success": false,
          "message": "استجابة غير صالحة من الخادم"
        };
      }
    } catch (e) {
      devLog('❌ خطأ في approveLoanRequest: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  static Future<Map<String, dynamic>> rejectLoanRequest(String requestId, String uid) async {
    try {
      devLog('❌ محاولة رفض الطلب المالي: $requestId');

      // ترميز requestId للتأكد من سلامة النقل
      final encodedId = Uri.encodeComponent(requestId);

      final response = await ApiService.post({
        'action': 'reject_loan_request',
        'request_id': encodedId,
        'uid': uid,
      });

      devLog('📊 استجابة الرفض: ${response.toString()}');

      if (response is Map<String, dynamic>) {
        return response;
      } else {
        return {
          "success": false,
          "message": "استجابة غير صالحة من الخادم"
        };
      }
    } catch (e) {
      devLog('❌ خطأ في rejectLoanRequest: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  // دالة إضافية للإلغاء (يمكن استخدام rejectLoanRequest أو إنشاء واحدة جديدة)
  static Future<Map<String, dynamic>> cancelFinancialRequest(
      String requestId,
      String uid
      ) async {
    try {
      devLog('🚫 محاولة إلغاء الطلب المالي: $requestId');

      // ترميز requestId للتأكد من سلامة النقل
      final encodedId = Uri.encodeComponent(requestId);

      final response = await ApiService.post({
        'action': 'reject_loan_request', // استخدم نفس دالة الرفض للإلغاء
        'request_id': encodedId,
        'uid': uid,
        'is_cancel': true, // أضف علامة للإلغاء إذا كان السيرفر يدعمها
      });

      devLog('📊 استجابة الإلغاء: ${response.toString()}');

      if (response is Map<String, dynamic>) {
        return response;
      } else {
        return {
          "success": false,
          "message": "استجابة غير صالحة من الخادم"
        };
      }
    } catch (e) {
      devLog('❌ خطأ في cancelFinancialRequest: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }
}