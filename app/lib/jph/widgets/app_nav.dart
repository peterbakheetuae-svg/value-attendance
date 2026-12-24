import 'package:flutter/material.dart';

import '../pages/attendance/attendance_report_page.dart';
import '../pages/cash/cashbox_hub_page.dart';
import '../pages/dashboard_employees/dashboard_page_team.dart';
import '../pages/dashboard_employers/dashboard_page.dart';
import '../pages/employees/employees_page.dart';
import '../pages/leads/leads_api.dart' show seesLeads;
import '../pages/leads/leads_dashboard_page.dart';
import '../pages/partner/partner_home.dart';
import '../pages/partner/partner_profile.dart';
import '../pages/profile/profile_page.dart';
import '../pages/settings/settings_page.dart';
import '../services/api_service.dart';
import '../services/jph_bridge.dart';

/// One place that decides where the bottom-bar tabs go, so an employee never lands on
/// the admin home or the employees list (the server refuses the data anyway).
class AppNav {
  /// Managers / HR / owner get the admin home (company or team totals); everyone else the employee home.
  /// (by permission only: the owner holds attendance.read_all like every other permission)
  static bool get adminHome => ApiService.can('attendance.read_all') || ApiService.can('attendance.read_team');

  /// how many home pages are alive (set by the two home pages) — the home is always the bottom of the stack
  static int homeAlive = 0;

  /// صفحة الموظفين: HR / the management only (a sales manager sees his team in the reports, not this page)
  static bool get seesEmployees => ApiService.can('employee.read_all');

  /// «تم التصفيه»: only the attendance report (and the settings, to sign out)
  static bool get settled => JphBridge.session.settled;

  /// «خدمات مكتبية»: attendance, leave, his profile and the settings
  static bool get attendanceOnly => JphBridge.session.attendanceOnly;

  /// a marketing company (075): its dashboard (0), its campaigns' leads (6) and the settings (3) — the same frame as everyone
  static bool get partner => JphBridge.session.role == 'marketing_partner';

  static Widget home({required String uid, required String name, required String role, String photo = ''}) => partner
      ? const PartnerDashboardPage()
      : settled
      ? AttendanceReportPage(uid: uid, name: name, role: role)
      : adminHome
      ? DashboardPage(uid: uid, name: name, role: role, photo: photo)
      : DashboardPageTeam(uid: uid, name: name, role: role, photo: photo);

  /// المالك / المدير العام and the accountant: «المالية» (the cashbox: payouts + ledger) instead of «الشخصي».
  static bool get financeTab => ApiService.can('cash.office') || ApiService.can('cash.hr_operate');

  /// who is signed in, as the pages pass it around (the side bar / «المزيد» open pages with it)
  static String? uid, name, role, photo;

  static Widget? page(int index, {required String uid, required String name, required String role, String photo = ''}) =>
      partner ? switch (index) {
        3 => SettingsPage(uid: uid, name: name, role: role, partner: true),
        6 => const LeadsDashboardPage(tab: true),   // the sales dashboard itself, read-only (the server scopes it)
        4 => const PartnerProfilePage(),
        _ => null,
      } : settled && index != 1 && index != 3 ? null : switch (index) {
        1 => AttendanceReportPage(uid: uid, name: name, role: role),
        2 => seesEmployees ? EmployeesPage(currentUserId: uid, currentUserName: name, currentUserRole: role) : null,
        3 => SettingsPage(uid: uid, name: name, role: role),
        4 => ProfilePage(uid: uid, name: name, role: role, photo: photo),
        5 => financeTab ? CashboxHubPage(uid: uid, name: name, role: role) : null,
        6 => seesLeads ? const LeadsDashboardPage(tab: true) : null,
        _ => null,
      };

  /// Tabs: 0 home · 5 المالية (finance users) · 6 لوحة السيلز · 1 attendance report · 2 employees · 3 settings · 4 profile (others).
  static void go(BuildContext context, int index,
      {required int current, required String uid, required String name, required String role, String photo = ''}) {
    if (uid.isNotEmpty) {
      AppNav.uid = uid;
      AppNav.name = name;
      AppNav.role = role;
      if (photo.isNotEmpty) AppNav.photo = photo;
    }
    if (index == current) return;
    if (index == 0) {
      // the home is already open under this page: go back to it as it is (no reloading the whole app)
      if (homeAlive > 0) {
        Navigator.of(context).popUntil((r) => r.isFirst);
        return;
      }
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => home(uid: uid, name: name, role: role, photo: photo)), (r) => false);
      return;
    }
    final p = page(index, uid: uid, name: name, role: role, photo: photo.isNotEmpty ? photo : (AppNav.photo ?? ''));
    if (p != null) Navigator.of(context).push(MaterialPageRoute(settings: RouteSettings(name: 'nav$index'), builder: (_) => p));
  }
}
