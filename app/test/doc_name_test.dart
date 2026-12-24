import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/core/doc_name.dart';
import 'package:jph_real_estate_hr/jph/forms/form_doc_templates.dart';
import 'package:jph_real_estate_hr/jph/forms/payment_voucher_pdf.dart';

/// «الاسم القانوني»: the built-in voucher's rows and the values handed to its template both carry it; without one the
/// display name prints — never a blank.
void main() {
  const legal = 'أحمد محمد عبد الرحمن';
  Object? cell(Map<String, dynamic> v, String label) => (v['rows'] as List).firstWhere((r) => r[0] == label)[1];

  test('the legal name, else the display name', () {
    expect(docName({'name': 'أحمد', 'nameOnDocs': legal}), legal);
    for (final empty in [null, '', '  ']) {
      expect(docName({'name': 'أحمد', 'nameOnDocs': empty}), 'أحمد');
    }
    expect(docName({'name': 'أحمد'}), 'أحمد', reason: 'an older record');
    expect(docName(null), '');
  });

  test('an advance voucher: built-in and template', () {
    final v = PaymentVoucher.payout({'id': 'p1', 'payoutKind': 'advance', 'toName': 'أحمد', 'toNameOnDocs': legal, 'amount': 2000, 'period': '2026-12-01'});
    expect(cell(v, 'صرفنا للسيد / ة'), legal);
    expect((v['docValues'] as Map)['recipient_name'], legal);
    final old = PaymentVoucher.payout({'id': 'p1', 'payoutKind': 'advance', 'toName': 'أحمد', 'amount': 2000});
    expect(cell(old, 'صرفنا للسيد / ة'), 'أحمد');
  });

  test('transfer and collection receipts', () {
    final t = PaymentVoucher.transfer({'id': 't1', 'direction': 'office_to_hr', 'amount': 5, 'executedByName': 'سامي', 'executedByNameOnDocs': legal,
      'receivedByName': 'هبة'});
    expect([cell(t, 'سلّمها'), cell(t, 'استلمها')], [legal, 'هبة']);
    expect([(t['docValues'] as Map)['executed_by'], (t['docValues'] as Map)['received_by']], [legal, 'هبة']);
    final r = PaymentVoucher.receipt({'id': 'r1', 'amount': 5, 'payerName': 'عميل', 'actualRecipientName': 'سامي', 'actualRecipientNameOnDocs': legal});
    expect([cell(r, 'استلمنا من السيد / ة'), cell(r, 'استلمها')], ['عميل', legal]);
  });

  test('client introduction: the template gets the name kept for the paper; an older form keeps its own', () {
    expect(clientIntroTemplateValues({'data': {'salesName': 'أحمد', 'salesNameOnDocs': legal}})['sales_name'], legal);
    expect(clientIntroTemplateValues({'data': {'salesName': 'أحمد'}})['sales_name'], 'أحمد');
    final withLead = clientIntroTemplateValues({'data': {'clientName': 'خالد'}}, lead: {'lead_project': 'برج النخيل', 'lead_budget': 3000000});
    expect([withLead['client_name'], withLead['lead_project'], withLead['lead_budget']], ['خالد', 'برج النخيل', 3000000]);
  });
}
