import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/services/job_card_service.dart';
import '../../core/services/pdf_page_renderer.dart'
    if (dart.library.js_interop) '../../core/services/pdf_page_renderer_web.dart';

Future<void> openJobCardViewer(
  BuildContext context,
  JobCardService service,
  JobCardMatch match,
) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => _JobCardViewer(service: service, match: match),
    ),
  );
}


/// Resolve the job card on demand instead of tying the day sheet's opening
/// or rebuilds to a network request. Only this button is busy while searching.
class DayJobCardButton extends StatefulWidget {
  const DayJobCardButton({
    super.key,
    required this.loadMatch,
    required this.openMatch,
  });

  final Future<JobCardMatch?> Function() loadMatch;
  final Future<void> Function(BuildContext, JobCardMatch) openMatch;

  @override
  State<DayJobCardButton> createState() => _DayJobCardButtonState();
}

class _DayJobCardButtonState extends State<DayJobCardButton> {
  JobCardMatch? _match;
  bool _checking = false;
  bool _notFound = false;
  bool _failed = false;

  Future<void> _open() async {
    if (_checking) return;
    if (_match == null) {
      setState(() {
        _checking = true;
        _notFound = false;
        _failed = false;
      });
      try {
        final match = await widget.loadMatch().timeout(const Duration(seconds: 12));
        if (!mounted) return;
        setState(() {
          _match = match;
          _notFound = match == null;
          _checking = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _checking = false;
          _failed = true;
        });
        return;
      }
    }

    // The driver may have opened history, an action, or moved to another day
    // during the lookup. Never put a late viewer on top of that screen.
    final match = _match;
    if (!mounted || match == null || ModalRoute.of(context)?.isCurrent != true) return;
    await widget.openMatch(context, match);
  }

  String get _label {
    if (_checking) return 'Checking Job Card…';
    if (_failed) return 'Retry Job Card';
    if (_notFound) return 'Job Card not available';
    final plan = _match?.jobCard.planType.name;
    return plan == null || plan == 'unknown'
        ? 'Open Job Card'
        : 'Open Job Card (${plan.toUpperCase()})';
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xFF1769AA), foregroundColor: Colors.white,
      disabledBackgroundColor: const Color(0xFF334B62),
      disabledForegroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      minimumSize: const Size(0, 44),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
    ),
    onPressed: _checking ? null : _open,
    child: Text(_label, textAlign: TextAlign.center),
  );
}

class _JobCardViewer extends StatefulWidget {
  const _JobCardViewer({required this.service, required this.match});

  final JobCardService service;
  final JobCardMatch match;

  @override
  State<_JobCardViewer> createState() => _JobCardViewerState();
}

class _JobCardViewerState extends State<_JobCardViewer> {
  late Future<Uint8List> _image = _loadPage().timeout(const Duration(seconds: 25));

  Future<Uint8List> _loadPage() async {
    final bytes = await widget.service.downloadJobCard(widget.match);
    if (!widget.match.originalFilename.toLowerCase().endsWith('.pdf')) {
      return bytes;
    }

    final page = widget.match.jobCard.pageNumber ?? 1;
    return const PdfPageRenderer().renderPage(bytes, page > 0 ? page : 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Job card · ${widget.match.jobCard.originalTurnCode}'),
      ),
      body: FutureBuilder<Uint8List>(
        future: _image,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not open this job card.'),
                  TextButton(
                    onPressed: () => setState(() => _image = _loadPage().timeout(const Duration(seconds: 25))),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            );
          }
          return InteractiveViewer(
            maxScale: 5,
            child: Center(
              child: Image.memory(snapshot.requireData, fit: BoxFit.contain,
                errorBuilder: (context, error, stack) => Column(
                  mainAxisSize: MainAxisSize.min, children: [
                    const Text('Could not display this job card.'),
                    TextButton(onPressed: () => setState(() => _image = _loadPage().timeout(const Duration(seconds: 25))), child: const Text('Try again')),
                  ])),
            ),
          );
        },
      ),
    );
  }
}
