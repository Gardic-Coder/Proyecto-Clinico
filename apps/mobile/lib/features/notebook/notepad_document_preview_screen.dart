import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../platform/export/docx_exporter.dart';
import '../../platform/export/export_transport.dart';
import '../../platform/export/pdf_exporter.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_models.dart';

/// Hoja clínica estructurada tipo Word/PDF antes de exportar o finalizar.
///
/// Muestra el texto ya ordenado según las secciones de la plantilla (sin cajas
/// de formulario) y permite:
/// - Exportar a PDF A4 multipágina (`PdfExporter.exportAndShare`)
/// - Exportar a DOCX OOXML (`DocxExporter.exportAndShare`)
/// - Guardar como terminado (`NoteStatus.finalized`) o borrador (`NoteStatus.draft`)
/// - Volver al bloc de notas para seguir ajustando resaltados
class NotepadDocumentPreviewScreen extends StatefulWidget {
  const NotepadDocumentPreviewScreen({
    super.key,
    required this.title,
    required this.templateTitle,
    required this.patientName,
    required this.sections,
    required this.onSaveNote,
    this.onExportPdf,
    this.onExportDocx,
    this.dateOverride,
  });

  final String title;
  final String templateTitle;
  final String? patientName;
  final List<DocumentSectionEntry> sections;
  final Future<void> Function(NoteStatus status) onSaveNote;
  final Future<String?> Function()? onExportPdf;
  final Future<String?> Function()? onExportDocx;
  final DateTime? dateOverride;

  @override
  State<NotepadDocumentPreviewScreen> createState() =>
      _NotepadDocumentPreviewScreenState();
}

class _NotepadDocumentPreviewScreenState
    extends State<NotepadDocumentPreviewScreen> {
  bool _busy = false;
  String? _statusMessage;

  String _effectiveDateStr() => (widget.dateOverride ?? DateTime.now())
      .toLocal()
      .toIso8601String()
      .split('T')
      .first;

  String _buildSubtitle(String dateStr) => [
        widget.templateTitle,
        if (widget.patientName != null && widget.patientName!.trim().isNotEmpty)
          'Paciente: ${widget.patientName!.trim()}',
        'Fecha: $dateStr',
      ].join('  ·  ');

  Future<void> _exportPdf() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final dateStr = _effectiveDateStr();
      final subtitle = _buildSubtitle(dateStr);

      if (widget.onExportPdf != null) {
        await widget.onExportPdf!();
      } else {
        await PdfExporter.exportAndShare(
          title: widget.title,
          subtitle: subtitle,
          sections: widget.sections,
          fileName: '${widget.title}_$dateStr.pdf',
        );
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = isWebExport
            ? 'PDF generado y descargado.'
            : 'PDF generado y listo para compartir o guardar.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = 'No se pudo exportar el PDF: $e';
      });
    }
  }

  Future<void> _exportDocx() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final dateStr = _effectiveDateStr();
      final subtitle = _buildSubtitle(dateStr);

      if (widget.onExportDocx != null) {
        await widget.onExportDocx!();
      } else {
        await DocxExporter.exportAndShare(
          title: widget.title,
          subtitle: subtitle,
          sections: widget.sections,
          fileName: '${widget.title}_$dateStr.docx',
        );
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = isWebExport
            ? 'DOCX generado y descargado.'
            : 'DOCX generado y listo para compartir o guardar.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = 'No se pudo exportar el DOCX: $e';
      });
    }
  }

  Future<void> _save(NoteStatus status) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await widget.onSaveNote(status);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = 'No se pudo guardar la nota: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dateStr = _effectiveDateStr();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Vista de documento'),
        actions: [
          IconButton(
            key: const ValueKey('doc_preview_export_docx_icon'),
            tooltip: 'Exportar DOCX',
            onPressed: _busy ? null : _exportDocx,
            icon: const Icon(Icons.description_outlined),
          ),
          IconButton(
            key: const ValueKey('doc_preview_export_pdf_icon'),
            tooltip: 'Exportar PDF',
            onPressed: _busy ? null : _exportPdf,
            icon: const Icon(Icons.picture_as_pdf_outlined),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              if (_statusMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    0,
                  ),
                  child: AppInlineBanner(
                    tone: AppBannerTone.info,
                    message: _statusMessage!,
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.outlineVariant),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: DefaultTextStyle(
                        style: const TextStyle(color: Color(0xFF1E232A)),
                        child: SelectionArea(
                          child: ListView.builder(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 28,
                            ),
                            itemCount: widget.sections.isEmpty
                                ? 2
                                : widget.sections.length + 1,
                            itemBuilder: (context, index) {
                              if (index == 0) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      widget.title,
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                        color: const Color(0xFF12263F),
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      [
                                        widget.templateTitle,
                                        if (widget.patientName != null &&
                                            widget.patientName!
                                                .trim()
                                                .isNotEmpty)
                                          'Paciente: ${widget.patientName!.trim()}',
                                        'Fecha: $dateStr',
                                      ].join('  ·  '),
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: const Color(0xFF5A6676),
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    const Divider(
                                      color: Color(0xFFD7DEE8),
                                      height: 1,
                                    ),
                                    const SizedBox(height: 18),
                                  ],
                                );
                              }
                              if (widget.sections.isEmpty) {
                                return Text(
                                  'No hay texto asignado todavía. Regresa al bloc de notas '
                                  'para escribir o resaltar secciones.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: const Color(0xFF5A6676),
                                    fontStyle: FontStyle.italic,
                                  ),
                                );
                              }
                              final sectionIndex = index - 1;
                              final entry = widget.sections[sectionIndex];
                              final prevGroup = sectionIndex > 0
                                  ? widget.sections[sectionIndex - 1]
                                      .sectionTitle
                                      ?.trim()
                                  : null;
                              return _buildStyledSectionItem(
                                theme,
                                entry,
                                previousGroupTitle: prevGroup,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('doc_preview_export_pdf_button'),
                          onPressed: _busy ? null : _exportPdf,
                          icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                          label: const Text('PDF'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('doc_preview_export_docx_button'),
                          onPressed: _busy ? null : _exportDocx,
                          icon: const Icon(Icons.description_outlined, size: 18),
                          label: const Text('DOCX'),
                        ),
                        TextButton(
                          key: const ValueKey('doc_preview_save_draft_button'),
                          onPressed:
                              _busy ? null : () => _save(NoteStatus.draft),
                          child: const Text('Borrador'),
                        ),
                        FilledButton.icon(
                          key: const ValueKey('doc_preview_finalize_button'),
                          onPressed:
                              _busy ? null : () => _save(NoteStatus.finalized),
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check_circle_outline, size: 18),
                          label: const Text('Guardar terminado'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStyledSectionItem(
    ThemeData theme,
    DocumentSectionEntry entry, {
    String? previousGroupTitle,
  }) {
    final children = <Widget>[];
    final groupTitle = entry.sectionTitle?.trim();
    if (groupTitle != null &&
        groupTitle.isNotEmpty &&
        groupTitle != previousGroupTitle) {
      if (previousGroupTitle != null && previousGroupTitle.isNotEmpty) {
        children.add(const SizedBox(height: 8));
      }
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                groupTitle.toUpperCase(),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: const Color(0xFF12263F),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 3),
              Container(height: 1.5, color: const Color(0xFF0F62FE)),
            ],
          ),
        ),
      );
    }

    switch (entry.style) {
      case SectionStyle.table:
        children.add(
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F9FC),
              border: Border.all(color: const Color(0xFFD7DEE8)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 120,
                  child: Text(
                    entry.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: const Color(0xFF0F62FE),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    entry.body,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF1E232A),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        break;

      case SectionStyle.bullets:
        final lines = entry.body
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList(growable: false);
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: const Color(0xFF0F62FE),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '•  ',
                          style: TextStyle(
                            color: Color(0xFF0F62FE),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            line,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: const Color(0xFF1E232A),
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
        break;

      case SectionStyle.narrative:
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label.toUpperCase(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: const Color(0xFF0F62FE),
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  entry.body,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: const Color(0xFF1E232A),
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        );
        break;
    }

    if (children.length == 1) return children.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
