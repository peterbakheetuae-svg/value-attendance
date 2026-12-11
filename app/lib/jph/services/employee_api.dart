// services/employee_api.dart
import 'api_service.dart';
import 'package:jph_real_estate_hr/core/dev_log.dart';

class EmployeeApi {
  // جلب جميع الموظفين النشطين (على رأس العمل)
  static Future<Map<String, dynamic>> getActiveEmployees() async {
    devLog('📤 جلب الموظفين النشطين');

    return ApiService.post({
      "action": "getActiveEmployees",
    });
  }
}
