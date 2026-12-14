import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'document_opener.dart';
import '../../core/widgets/day_details_panel.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/services/job_card_service.dart';
import '../../core/models/job_card.dart';

class DayDocumentLinks extends StatefulWidget {
  const DayDocumentLinks({required this.date, this.loadDocuments, this.loadActiveBaseDocument, this.loadJobCardDayCodes, this.openDocument, this.compact = false, this.tile = false, super.key});
  final DateTime date;
  final bool compact;
  final bool tile;
  final Future<List<Map<String, dynamic>>> Function(DateTime)? loadDocuments;
  final Future<String?> Function(DateTime)? loadActiveBaseDocument;
  final Future<List<String>> Function(String, DateTime)? loadJobCardDayCodes;
  final Future<void> Function(Map<String, dynamic>)? openDocument;
  @override
  State<DayDocumentLinks> createState() => _DayDocumentLinksState();
}

class _DayDocumentLinksState extends State<DayDocumentLinks> {
  late Future<List<Map<String, dynamic>>> _documents;
  String? _opening;
  bool _expanded = false;
  @override
  void initState() { super.initState(); _documents = _load(); }

  Future<List<Map<String, dynamic>>> _load() async {
    if (widget.loadDocuments != null) {
      final rows = await _filterJobCards(await widget.loadDocuments!(widget.date));
      if (widget.loadActiveBaseDocument == null) return rows;
      final active = await widget.loadActiveBaseDocument!(widget.date);
      return rows.where((row) => row['detected_type'] != 'base_roster' ||
          row['id'] == active).toList();
    }
    final client = Supabase.instance.client;
    const columns = 'id, original_filename, detected_type, storage_path, created_at';
    final rows = await client.from('roster_documents')
        .select(columns)
        .eq('processing_status', 'processed')
        .contains('identified_dates', [widget.date.toIso8601String().substring(0, 10)])
        .order('created_at', ascending: false);
    final active = await DutyResolver(supabase: client).getBaseRosterDocumentIdForDate(widget.date);
    final visible = rows.where((row) => row['detected_type'] != 'base_roster' ||
        row['id'] == active).toList();
    // Projected roster cycles can extend beyond their initially indexed dates.
    if (active != null && !visible.any((row) => row['id'] == active)) {
      final base = await client.from('roster_documents').select(columns)
          .eq('id', active).eq('processing_status', 'processed').maybeSingle();
      if (base != null) visible.add(base);
    }
    visible.sort((a, b) => (b['created_at']?.toString() ?? '')
        .compareTo(a['created_at']?.toString() ?? ''));
    return _filterJobCards(visible);
  }

  Future<List<Map<String, dynamic>>> _filterJobCards(
    List<Map<String, dynamic>> rows,
  ) async {
    final date = widget.date;
    final include = await Future.wait(rows.map((row) async {
      if (row['detected_type'] != 'job_card') return true;
      final id = row['id']?.toString();
      if (id == null || id.isEmpty) return false;
      final codes = await (widget.loadJobCardDayCodes?.call(id, date) ??
          JobCardService().findDocumentDayCodesForDate(id, date));
      return codes.any((code) =>
          JobCard.applicableDaysForCode(code).contains(date.weekday));
    }));
    return [for (var i = 0; i < rows.length; i++) if (include[i]) rows[i]];
  }

  Future<void> _open(Map<String, dynamic> row) async {
    if (_opening != null) return;
    setState(() => _opening = row['id'].toString());
    try {
      if (widget.openDocument != null) {
        await widget.openDocument!(row);
      } else {
        await openUploadedDocument(() => Supabase.instance.client.storage
            .from('roster-documents').createSignedUrl(row['storage_path'] as String, 300));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not open this uploaded document. Please retry.')));
      }
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  String _label(dynamic type) => switch (type?.toString()) {
    '7_day' || '7_day_amendment' || 'seven_day_amendment' => '7-day sheet',
    '10_day' || '10_day_amendment' || 'ten_day_amendment' => '10-day sheet',
    '48_hour' || '48_hour_amendment' || 'forty_eight_hour_amendment' => '48-hour sheet',
    'base_roster' => 'Base Roster',
    'annual_leave_roster' => 'Annual Leave Roster',
    'job_card' => 'Job Card',
    _ => (type?.toString() ?? 'Document').replaceAll('_', ' '),
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _documents,
    builder: (context, snapshot) {
      if (widget.tile) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final rows = snapshot.data ?? [];
        return DayActionTile(icon: Icons.description_outlined,
          label: loading ? 'Documents…' : snapshot.hasError ? 'Retry documents' : 'Documents (${rows.length})',
          onTap: loading ? null : snapshot.hasError
              ? () => setState(() => _documents = _load())
              : () => showModalBottomSheet<void>(context: context,
                  isScrollControlled: true, showDragHandle: true,
                  builder: (sheetContext) => SafeArea(child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * .7),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('Documents (${rows.length})', style: Theme.of(sheetContext).textTheme.titleLarge),
                        if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No documents available')),
                        for (final row in rows) ListTile(
                          title: Text(_label(row['detected_type'])),
                          subtitle: Text(row['original_filename']?.toString() ?? 'Uploaded document'),
                          trailing: const Icon(Icons.open_in_new),
                          onTap: () => _open(row),
                        ),
                      ]),
                    ),
                  )),
                ));
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(padding: EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator());
      }
      if (snapshot.hasError) {
        return TextButton.icon(
          onPressed: () => setState(() => _documents = _load()),
          icon: const Icon(Icons.refresh), label: const Text('Retry uploaded documents'));
      }
      final rows = snapshot.data ?? [];
      if (rows.isEmpty) return const SizedBox.shrink();
      if (widget.compact) {
        return Column(children: [
          ListTile(contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text('Documents (${rows.length})'),
            trailing: Icon(_expanded ? Icons.expand_less : Icons.chevron_right),
            onTap: () => setState(() => _expanded = !_expanded)),
          if (_expanded) for (final row in rows)
            ListTile(contentPadding: const EdgeInsets.only(left: 12),
              title: Text(_label(row['detected_type'])),
              subtitle: Text(row['original_filename']?.toString() ?? 'Uploaded document',
                maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.open_in_new),
              onTap: _opening == null ? () => _open(row) : null),
          const Divider(height: 1),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Uploaded documents', style: TextStyle(fontWeight: FontWeight.w800))),
          if (rows.length > 1)
            IconButton(
              tooltip: _expanded ? 'Show latest upload only' : 'Show all uploads (${rows.length})',
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            ),
        ]),
        for (final row in (_expanded ? rows : rows.take(1)))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(_label(row['detected_type'])),
            subtitle: Text(row['original_filename']?.toString() ?? 'Uploaded document'),
            trailing: _opening == row['id'].toString()
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.open_in_new),
            onTap: _opening == null ? () => _open(row) : null,
          ),
        const Divider(),
      ]);
    },
  );
}
