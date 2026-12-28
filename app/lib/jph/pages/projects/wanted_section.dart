import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import '../leads/buyer_request.dart';
import '../leads/lead_page.dart' show openLead;
import '../leads/leads_api.dart';

/// «مطلوب» beside المشاريع / إعادة بيع / إيجار (owner, 2026-12-27): what the clients are looking for — written here, on the
/// client's page or on Value Aqar. Everyone who sells sees what is wanted and with whom; the client himself only for his
/// salesman and the management (the server sends his name to nobody else).
class WantedSection extends StatefulWidget {
  final String query;
  final int sort; // الأحدث / الميزانية
  final bool grid, headerAdd;
  final ValueListenable<int>? addSignal;
  const WantedSection({super.key, this.query = '', this.sort = 0, this.grid = false, this.headerAdd = false, this.addSignal});

  @override
  State<WantedSection> createState() => _WantedSectionState();
}

class _WantedSectionState extends State<WantedSection> {
  Map<String, dynamic>? _d;
  int _tab = 0;
  static const _tabs = ['all', 'buy', 'rent', 'summer', 'closed'];

  @override
  void initState() {
    super.initState();
    widget.addSignal?.addListener(_add);
    _load();
  }

  @override
  void dispose() {
    widget.addSignal?.removeListener(_add);
    super.dispose();
  }

  Future<void> _load() async {
    final r = await lget('/leads/requests');
    if (mounted) setState(() => _d = r);
  }

  Future<void> _add() async {
    if (_d?['canAdd'] != true) return;
    if (await editBuyerRequest(context, context.read<AppController>().isDark, canCreateLead: _d?['canCreateLead'] == true)) _load();
  }

  bool _in(Map<String, dynamic> x, String tab) => tab == 'closed' ? x['closed'] == true : x['closed'] != true && (tab == 'all' || x['purpose'] == tab);

  List<Map<String, dynamic>> _shown(List<Map<String, dynamic>> all) {
    final q = widget.query.trim();
    final list = all.where((x) => _in(x, _tabs[_tab]) && (q.isEmpty ||
        [for (final k in ['unitType', 'place', 'projectName', 'clientName', 'phone', 'salesName', 'notes']) x[k] ?? ''].join(' ').contains(q))).toList();
    if (widget.sort == 1) list.sort((a, b) => ((b['maxPrice'] as num?) ?? 0).compareTo((a['maxPrice'] as num?) ?? 0));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<AppController>().isDark;
    final d = _d;
    if (d == null) return const Center(child: CircularProgressIndicator());
    if (d['success'] != true) return Center(child: JphUi.loadFailed('${d['message'] ?? tr('حصل خطأ')}', () { setState(() => _d = null); _load(); }));
    final all = ll(d['requests']), shown = _shown(all);
    int count(String t) => all.where((x) => _in(x, t)).length;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: d['canAdd'] == true && !widget.headerAdd
          ? FloatingActionButton.extended(backgroundColor: Glass.blue, foregroundColor: Colors.white, onPressed: _add,
              icon: const Icon(Icons.add_rounded), label: Text(tr('إضافة طلب')))
          : null,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: GlassSegments(
                isDark: isDark, big: false, selected: _tab, onTap: (i) => setState(() => _tab = i),
                items: [(tr('الكل'), count('all')), for (final p in requestPurposes.entries) (tr(p.value), count(p.key)), (tr('اتقفل'), count('closed'))],
              ),
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: LayoutBuilder(builder: (context, c) {
              final cols = widget.grid ? math.max(1, (c.maxWidth / 330).floor()) : 1;
              return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 90), children: [
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(all.isEmpty ? tr('لسه مفيش طلبات — ضيف اللي العميل بيدوّر عليه') : tr('مفيش طلب هنا'),
                        textAlign: TextAlign.center, style: TextStyle(color: Glass.muted(isDark), fontSize: 14)),
                  ),
                for (var i = 0; i < shown.length; i += cols)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var j = i; j < i + cols; j++) ...[
                          if (j > i) const SizedBox(width: 10),
                          Expanded(child: j < shown.length ? _card(isDark, shown[j]) : const SizedBox.shrink()),
                        ],
                      ]),
                    ),
                  ),
              ]);
            }),
          ),
        ),
      ]),
    );
  }

  Widget _card(bool isDark, Map<String, dynamic> x) {
    final color = requestColor(x['purpose']), sees = x['sees'] == true, closed = x['closed'] == true;
    final type = '${x['unitType'] ?? ''}'.trim(), place = ['${x['place'] ?? ''}'.trim(), '${x['projectName'] ?? ''}'.trim()].where((s) => s.isNotEmpty).join(' · ');
    final area = requestArea(x), sub = TextStyle(fontSize: 12.5, height: 1.45, color: JphUi.sub(isDark));
    final card = Container(
      padding: const EdgeInsets.all(14),
      decoration: JphUi.box(isDark),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          JphUi.iconTile(isDark, Icons.manage_search_rounded, color),
          const SizedBox(width: 11),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(type.isEmpty ? tr('عقار') : type, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
              if (place.isNotEmpty) Text(place, style: sub),
            ]),
          ),
          if (x['canWork'] == true)
            PopupMenuButton<String>(
              tooltip: tr('خيارات'),
              icon: Icon(Icons.more_vert_rounded, color: JphUi.sub(isDark)),
              onSelected: (v) async {
                final ok = v == 'edit'
                    ? await editBuyerRequest(context, isDark, lead: {'id': x['leadId']}, request: x)
                    : await setRequestOpen(context, x['leadId'], v == 'open', id: x['id']);
                if (ok) _load();
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'edit', child: Text(tr('عدّل الطلب'))),
                // one whose lead ended opens again from the lead's stage
                if (x['closedByStage'] != true) PopupMenuItem(value: closed ? 'open' : 'close', child: Text(closed ? tr('افتحه تاني') : tr('اقفل الطلب'))),
              ],
            ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          JphUi.chip(tr(requestPurposes[x['purpose']] ?? ''), color),
          if (x['maxPrice'] != null) JphUi.chip('${tr('لحد')} ${JphUi.money(x['maxPrice'])}', Ar.accent),
          if (area.isNotEmpty) JphUi.chip(area, Ar.tan),
          if ('${x['floor'] ?? ''}'.isNotEmpty) JphUi.chip('${tr('الدور')} ${x['floor']}', Ar.tan),
          if (x['source'] == 'valueaqar') JphUi.chip(tr('فاليو عقار'), Ar.info),
          if (closed) JphUi.chip(tr('اتقفل'), Ar.grey),
        ]),
        if ('${x['notes'] ?? ''}'.trim().isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text('${x['notes']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: sub)),
        const SizedBox(height: 10),
        if (widget.grid) const Spacer(),
        Row(children: [
          Icon(sees && x['bySales'] != true ? Icons.person_rounded : Icons.support_agent_rounded, size: 17, color: JphUi.sub(isDark)),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              // one a salesman wrote on Value Aqar is his: his name alone (owner 2026-12-28)
              [if (sees && x['bySales'] != true) '${tr('العميل')}: ${x['clientName']}', '${tr('السيلز')}: ${x['salesName'] ?? tr('مش متوزع')}'].join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: JphUi.text(isDark)),
            ),
          ),
          const SizedBox(width: 6),
          Text(agoAr(x['createdAt']), style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark))),
        ]),
      ]),
    );
    if (!sees) return Opacity(opacity: closed ? 0.6 : 1, child: card);
    return Opacity(
      opacity: closed ? 0.6 : 1,
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('wanted-${x['id']}'),
          borderRadius: BorderRadius.circular(20),
          onTap: () async { await openLead(context, '${x['leadId']}'); _load(); },
          child: card,
        ),
      ),
    );
  }
}
