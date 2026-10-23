import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:open_file/open_file.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/const/app_colors.dart';

/// In-app viewer for a downloaded Field Service report (PDF): pinch to
/// zoom, swipe between pages, share, or open in another app.
class ReportViewerScreen extends StatefulWidget {
  final File file;
  final String title;

  const ReportViewerScreen({super.key, required this.file, required this.title});

  @override
  State<ReportViewerScreen> createState() => _ReportViewerScreenState();
}

class _ReportViewerScreenState extends State<ReportViewerScreen> {
  late final PdfControllerPinch _controller;

  @override
  void initState() {
    super.initState();
    _controller = PdfControllerPinch(
      document: PdfDocument.openFile(widget.file.path),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _share() => SharePlus.instance.share(
    ShareParams(
      files: [XFile(widget.file.path, mimeType: 'application/pdf')],
      subject: 'Field Service Report: ${widget.title}',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black87;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : const Color(0xFFF1F2F4),
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: fg,
            size: 22,
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Report',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
            PdfPageNumber(
              controller: _controller,
              builder: (context, loadingState, page, pagesCount) => Text(
                loadingState == PdfLoadingState.success
                    ? 'Page $page of $pagesCount'
                    : widget.title,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Open in another app',
            onPressed: () => OpenFile.open(widget.file.path),
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedLinkSquare02,
              color: fg,
              size: 22,
            ),
          ),
          IconButton(
            tooltip: 'Share',
            onPressed: _share,
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedShare08,
              color: fg,
              size: 22,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: PdfViewPinch(
        controller: _controller,
        backgroundDecoration: BoxDecoration(
          color: isDark ? const Color(0xFF121212) : const Color(0xFFF1F2F4),
        ),
        builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
          options: const DefaultBuilderOptions(),
          documentLoaderBuilder: (_) => const Center(
            child: CircularProgressIndicator(color: primaryColor),
          ),
          pageLoaderBuilder: (_) => const Center(
            child: CircularProgressIndicator(color: primaryColor),
          ),
          errorBuilder: (_, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'This report could not be displayed.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: fg),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () => OpenFile.open(widget.file.path),
                    child: const Text('Open in another app'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
