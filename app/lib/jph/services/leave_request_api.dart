import 'api_service.dart';
import 'package:jph_real_estate_hr/core/dev_log.dart';

class LeaveRequestApi {
  static Future<Map<String, dynamic>> submitLeaveRequest({
    required String uid,
    required String leaveType,
    required String fromDate,
    required String toDate,
    required String reason,
    String? image,
  }) async {
    try {
      final data = {
        "action": "submitLeaveRequest",
        "uid": uid,
        "leaveType": leaveType,
        "fromDate": fromDate,
        "toDate": toDate,
        "reason": reason,
        "image": image ?? "",
      };

      devLog('📤 إرسال طلب إجازة: $data');
      return await ApiService.post(data);
    } catch (e) {
      devLog('❌ خطأ في إرسال طلب الإجازة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  static Future<Map<String, dynamic>> getLeaveRequests(String uid) async {
    try {
      devLog('📤 جلب طلبات الإجازة لـ UID: $uid');

      final result = await ApiService.post({
        "action": "getLeaveRequests",
        "uid": uid,
      });

      devLog('📊 استجابة جلب طلبات الإجازة للمستخدم: ${result.toString()}');

      // تحسين معالجة الاستجابة
      if (result["success"] == true) {
        // الحصول على الإحصائيات من الاستجابة
        final stats = result["stats"] ?? {};

        return {
          "success": true,
          "stats": {
            "pending": stats["pending"] ?? 0,
            "approved": stats["approved"] ?? 0,
            "rejected": stats["rejected"] ?? 0,
            "cancelled": stats["cancelled"] ?? 0,
          },
          "requests": result["requests"] ?? [],
          "message": result["message"] ?? "تم جلب البيانات بنجاح",
        };
      } else {
        return {
          "success": result["success"] ?? false,
          "message": result["message"] ?? "حدث خطأ في جلب البيانات",
          "stats": {
            "pending": 0,
            "approved": 0,
            "rejected": 0,
            "cancelled": 0,
          },
          "requests": [],
        };
      }
    } catch (e) {
      devLog('❌ خطأ في جلب طلبات الإجازة للمستخدم: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e",
        "stats": {
          "pending": 0,
          "approved": 0,
          "rejected": 0,
          "cancelled": 0,
        },
        "requests": [],
      };
    }
  }

  static Future<Map<String, dynamic>> submitLeaveRequestByManager({
    required String uid, // المدير
    required String employeeId, // الموظف المختار
    required String leaveType,
    required String fromDate,
    required String toDate,
    required String reason,
    String? image,
    String? fromTime,
    String? toTime,
  }) async {
    final data = {
      if (fromTime != null) "fromTime": fromTime,
      if (toTime != null) "toTime": toTime,
      "action": "submitLeaveRequestByManager",
      "uid": uid, // المدير
      "employeeId": employeeId, // الموظف
      "leaveType": leaveType,
      "fromDate": fromDate,
      "toDate": toDate,
      "reason": reason,
      "image": image ?? "",
      "ceoConfirm": "مقبؤل",
      "reviewedBy": uid, // المدير
      "status": "مقبؤل",
    };

    devLog('📤 إرسال طلب إجازة من قبل المدير:');
    devLog('  action: ${data["action"]}');
    devLog('  uid (المدير): $uid');
    devLog('  employeeId: $employeeId');
    devLog('  leaveType: $leaveType');
    devLog('  fromDate: $fromDate');
    devLog('  toDate: $toDate');
    devLog('  reason: $reason');
    devLog('  image: ${image != null ? "موجود" : "غير موجود"}');

    return ApiService.post(data);
  }



  /// ✅ جلب جميع طلبات الإجازة (للمدير/صاحب العمل)
  static Future<Map<String, dynamic>> getAllLeaveRequests() async {
    try {
      devLog('👔 جلب جميع طلبات الإجازة (للمدير)');

      final result = await ApiService.post({
        "action": "getAllLeaveRequests",
      });

      devLog('📊 استجابة جلب جميع طلبات الإجازة: ${result.toString()}');

      // تحسين معالجة الاستجابة بناءً على تنسيق ReqBin
      if (result["success"] == true) {
        // البيانات تأتي بالفعل منسقة من الـ API
        final stats = result["stats"] ?? {};

        return {
          "success": true,
          "stats": {
            "pending": stats["pending"] ?? 0,
            "approved": stats["approved"] ?? 0,
            "rejected": stats["rejected"] ?? 0,
            "cancelled": stats["cancelled"] ?? 0,
          },
          "requests": result["requests"] ?? [],
          "count": result["count"] ?? (result["requests"]?.length ?? 0),
          "message": result["message"] ?? "تم جلب البيانات بنجاح",
        };
      } else {
        return {
          "success": result["success"] ?? false,
          "message": result["message"] ?? "حدث خطأ في جلب البيانات",
          "stats": {
            "pending": 0,
            "approved": 0,
            "rejected": 0,
            "cancelled": 0,
          },
          "requests": [],
          "count": 0,
        };
      }
    } catch (e) {
      devLog('❌ خطأ في جلب جميع طلبات الإجازة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال بالخادم: $e",
        "stats": {
          "pending": 0,
          "approved": 0,
          "rejected": 0,
          "cancelled": 0,
        },
        "requests": [],
        "count": 0,
      };
    }
  }

  /// ✅ الموافقة على طلب إجازة
  static Future<Map<String, dynamic>> approveLeaveRequest(String requestId, String uid) async {
    try {
      devLog('✅ الموافقة على طلب إجازة: $requestId بواسطة $uid');
      return await ApiService.post({
        "action": "approve_leave_request",
        "request_id": requestId,
        "uid": uid,
      });
    } catch (e) {
      devLog('❌ خطأ في الموافقة على طلب الإجازة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  /// ✅ رفض طلب إجازة
  static Future<Map<String, dynamic>> rejectLeaveRequest(String requestId, String uid) async {
    try {
      devLog('❌ رفض طلب إجازة: $requestId بواسطة $uid');
      return await ApiService.post({
        "action": "reject_leave_request",
        "request_id": requestId,
        "uid": uid,
      });
    } catch (e) {
      devLog('❌ خطأ في رفض طلب الإجازة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }

  /// ✅ إلغاء طلب الإجازة
  static Future<Map<String, dynamic>> cancelLeaveRequest({
    required String uid,
    required String requestId,
  }) async {
    try {
      devLog('🗑️ إلغاء طلب الإجازة:');
      devLog('  uid: $uid');
      devLog('  requestId: $requestId');

      return await ApiService.post({
        "action": "cancelLeaveRequest",
        "uid": uid,
        "requestId": requestId,
      });
    } catch (e) {
      devLog('❌ خطأ في إلغاء طلب الإجازة: $e');
      return {
        "success": false,
        "message": "حدث خطأ في الاتصال: $e"
      };
    }
  }
}