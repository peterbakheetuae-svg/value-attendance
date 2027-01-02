import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../../services/uuid_v4.dart';
import '../../widgets/jph_form_ui.dart';
import 'leads_api.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

const aqarTeal = Color(0xFF17A589);

/// the lead's «فاليو عقار» tab (owner 2027-01-02): the conversation the customer has with the company on the site, answered
/// from here. The messages live on Value Aqar: read when the tab opens, then only what is newer — every half minute while it
/// is on the screen, and not at all once five quiet minutes pass (a customer's message rings the salesman anyway).
class LeadAqarChat extends StatefulWidget {
  final bool isDark;
  final Object? leadId;
  const LeadAqarChat({super.key, required this.isDark, required this.leadId});

  @override
  State<LeadAqarChat> createState() => _LeadAqarChatState();
}

class _LeadAqarChatState extends State<LeadAqarChat> with WidgetsBindingObserver {
  static const _every = Duration(seconds: 30), _looks = 10;   // ten looks with nothing new or typed (five minutes), then it rests
  final _text = TextEditingController();
  List<Map<String, dynamic>> _m = [];
  Map<String, dynamic> _d = {};
  bool _loading = true, _busy = false, _asking = false;
  String _error = '';
  Timer? _tick;
  int _left = _looks;
  String _id = uuidV4(), _idFor = '';   // the same text sent again after a fault is the same message

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _refresh();
    } else {
      _tick?.cancel();
    }
  }

  void _watch() {
    _tick?.cancel();
    _tick = Timer.periodic(_every, (t) {
      if (--_left < 0) {
        t.cancel();
        if (mounted) setState(() {});
      } else {
        _load();
      }
    });
  }

  void _refresh() {
    _left = _looks;
    _load();
  }

  Future<void> _load() async {
    if (_asking) return;
    _asking = true;
    final after = _m.isEmpty ? '' : '?after=${Uri.encodeQueryComponent('${_m.last['at']}')}';
    final r = await lget('/leads/${widget.leadId}/aqar-chat$after');
    _asking = false;
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r['success'] == false) {
        _error = '${r['message'] ?? tr('حصلت مشكلة')}';
        return;
      }
      _error = '';
      _d = r;
      final have = {for (final x in _m) x['id']}, fresh = ll(r['messages']).where((x) => !have.contains(x['id'])).toList();
      if (fresh.isNotEmpty) {
        _m = [..._m, ...fresh];
        _left = _looks;
      }
    });
    if (_error.isEmpty && !(_tick?.isActive ?? false) && _left > 0) _watch();
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty || _busy) return;
    if (t != _idFor) {
      _id = uuidV4();
      _idFor = t;
    }
    setState(() => _busy = true);
    final r = await lpost('/leads/${widget.leadId}/aqar-chat', {'id': _id, 'body': t, 'lead': _d['lead']}, ok: tr('اتبعتت ✅'));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['success'] == false) return JphUi.toast(context, r);
    _text.clear();
    _idFor = '';
    if (r['masked'] == true) JphUi.toast(context, {'success': true, 'message': tr('اتبعتت، والرقم أو اللينك اتخفى لحد الحجز')});
    _refresh();
  }

  Widget _bubble(Map<String, dynamic> x) {
    final isDark = widget.isDark, his = x['side'] == 'customer', file = x['file'];
    return Align(
      alignment: his ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: his ? (isDark ? Colors.white10 : const Color(0xFFF1F0EE)) : aqarTeal.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if ('${x['body']}'.isNotEmpty) Text('${x['body']}', style: TextStyle(color: JphUi.text(isDark))),
          if (file != null)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(file == 'image' ? Icons.image_rounded : Icons.picture_as_pdf_rounded, size: 18, color: JphUi.sub(isDark)),
              const SizedBox(width: 6),
              Flexible(child: Text('${x['fileName'] ?? tr('ملف')} — ${tr('افتحه من فاليو عقار')}', style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark)))),
            ]),
          const SizedBox(height: 4),
          Text([his ? tr('رد العميل') : '${x['by'] ?? ''}', whenAr(x['at']), if (x['masked'] == true) tr('اتخفى رقم أو لينك')].join(' · '),
              style: TextStyle(fontSize: 11, color: JphUi.sub(isDark))),
        ]),
      ),
    );
  }

  Widget _note(IconData i, String s) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, size: 16, color: aqarTeal),
          const SizedBox(width: 6),
          Expanded(child: Text(s, style: TextStyle(fontSize: 12, height: 1.5, color: JphUi.sub(widget.isDark)))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark, asleep = !_loading && _error.isEmpty && !(_tick?.isActive ?? false);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: _d['masking'] == true ? _note(Icons.shield_rounded, tr('أرقام التليفون واللينكات بتتخفي في المحادثة لحد الحجز')) : const SizedBox()),
        IconButton(tooltip: tr('تحديث'), icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ]),
      if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (_error.isNotEmpty) _note(Icons.error_outline_rounded, _error),
      if (!_loading && _error.isEmpty && _d['available'] != true) _note(Icons.info_outline_rounded, tr('المحادثة مش متاحة للطلب ده على فاليو عقار')),
      if (!_loading && _error.isEmpty && _d['available'] == true && _m.isEmpty)
        Padding(padding: const EdgeInsets.all(16), child: Text(tr('لسه مفيش رسايل على فاليو عقار مع العميل ده — اكتب أول رسالة'), style: TextStyle(color: JphUi.sub(isDark)))),
      for (final x in _m) _bubble(x),
      if (asleep && _m.isNotEmpty) _note(Icons.pause_circle_outline_rounded, tr('التحديث التلقائي وقف — دوس تحديث عشان تشوف الجديد')),
      if (_d['closed'] == true) _note(Icons.lock_rounded, tr('المحادثة دي اتقفلت من فاليو عقار')),
      if (_d['canWrite'] == true)
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _text,
              minLines: 1,
              maxLines: 4,
              maxLength: 2000,
              decoration: JphUi.field(isDark, tr('اكتب ردك للعميل')).copyWith(counterText: ''),
              style: TextStyle(color: JphUi.text(isDark)),
              onChanged: (_) {
                _left = _looks;
                if (!(_tick?.isActive ?? false)) _watch();
              },
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filled(
            tooltip: tr('إرسال'),
            style: IconButton.styleFrom(backgroundColor: aqarTeal, foregroundColor: Colors.white, minimumSize: const Size(48, 48)),
            onPressed: _busy ? null : _send,
            icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Icon(Icons.send_rounded),
          ),
        ]),
    ]);
  }
}
