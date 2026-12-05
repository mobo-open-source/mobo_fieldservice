import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:pdfx/pdfx.dart';

import '../../../core/const/app_colors.dart';

/// In-app viewer for a downloaded Field Service report (PDF): pinch to
/// zoom and swipe between pages. View only: no download or share actions.
class ReportViewerScreen extends StatefulWidget {
  /// The downloaded PDF file to display.
  final File file;
  /// Report title, shown in the app bar until the page count is known.
  final String title;

  const ReportViewerScreen({super.key, required this.file, required this.title});

  @override
  State<ReportViewerScreen> createState() => _ReportViewerScreenState();
}

/// State for [ReportViewerScreen]: owns the PDF controller.
class _ReportViewerScreenState extends State<ReportViewerScreen> {
  /// Controller for the pinch-zoom PDF view; opens [ReportViewerScreen.file].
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

  /// Builds the app bar (with a "Page x of y" subtitle) and the pinch-zoom PDF
  /// view, with loaders while loading and a plain message if the file cannot
  /// be rendered.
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
      ),
      body: SafeArea(top: false, child: PdfViewPinch(
        controller: _controller,
        backgroundDecoration: BoxDecoration(
          color: isDark ? const Color(0xFF121212) : const Color(0xFFF1F2F4),
        ),
        builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
          options: const DefaultBuilderOptions(),
          documentLoaderBuilder: (_) => const Center(
            child: MoboLoader(color: primaryColor),
          ),
          pageLoaderBuilder: (_) => const Center(
            child: MoboLoader(color: primaryColor),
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
                ],
              ),
            ),
          ),
        ),
      )),
    );
  }
}
