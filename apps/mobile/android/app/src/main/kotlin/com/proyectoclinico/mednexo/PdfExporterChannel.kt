package com.proyectoclinico.mednexo

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * Genera documentos PDF A4 multipágina nativos usando [PdfDocument] (cero
 * dependencias externas) y comparte archivos temporales (PDF/DOCX) vía
 * [FileProvider] con limpieza automática de temporales.
 */
class PdfExporterChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "mednexo/pdf_exporter"
        private const val pageWidth = 595 // A4 @ 72 dpi
        private const val pageHeight = 842
        private const val marginX = 48f
        private const val marginTop = 52f
        private const val marginBottom = 48f
        private const val contentWidth = (pageWidth - 96)

        fun cleanupExportsDir(activity: Activity, maxAgeMs: Long = 0L) {
            val exportDir = File(activity.cacheDir, "exports")
            if (!exportDir.exists() || !exportDir.isDirectory) return
            val now = System.currentTimeMillis()
            exportDir.listFiles()?.forEach { file ->
                if (maxAgeMs <= 0L || (now - file.lastModified()) >= maxAgeMs) {
                    file.delete()
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exportAndSharePdf" -> handleExportPdf(call, result)
            "shareFileBytes" -> handleShareBytes(call, result)
            "cleanupExports" -> {
                cleanupExportsDir(activity, maxAgeMs = 0L)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleExportPdf(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title")?.trim().orEmpty().ifEmpty { "Nota clínica" }
        val subtitle = call.argument<String>("subtitle")?.trim().orEmpty()
        val fileNameRaw = call.argument<String>("fileName")?.trim().orEmpty().ifEmpty { "nota_clinica.pdf" }
        val fileName = if (fileNameRaw.endsWith(".pdf", ignoreCase = true)) fileNameRaw else "$fileNameRaw.pdf"
        @Suppress("UNCHECKED_CAST")
        val sections = call.argument<List<Map<String, Any?>>>("sections") ?: emptyList()

        try {
            cleanupExportsDir(activity, maxAgeMs = 0L)
            val outFile = buildPdf(
                title = title,
                subtitle = subtitle,
                sections = sections,
                fileName = sanitizeFileName(fileName)
            )
            shareFile(
                file = outFile,
                mimeType = "application/pdf",
                title = title,
                chooserTitle = "Exportar nota en PDF"
            )
            result.success(outFile.absolutePath)
        } catch (e: Exception) {
            result.error("pdf_export_error", e.message ?: "Error al generar PDF", null)
        }
    }

    private fun handleShareBytes(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val fileNameRaw = call.argument<String>("fileName")?.trim().orEmpty().ifEmpty { "nota_clinica.docx" }
        val mimeType = call.argument<String>("mimeType")?.trim().orEmpty()
            .ifEmpty { "application/vnd.openxmlformats-officedocument.wordprocessingml.document" }
        val title = call.argument<String>("title")?.trim().orEmpty().ifEmpty { "Nota clínica" }
        val chooserTitle = call.argument<String>("chooserTitle")?.trim().orEmpty().ifEmpty { "Exportar nota" }

        if (bytes == null || bytes.isEmpty()) {
            result.error("invalid_args", "bytes requeridos", null)
            return
        }

        try {
            cleanupExportsDir(activity, maxAgeMs = 0L)
            val exportDir = File(activity.cacheDir, "exports").apply { mkdirs() }
            val outFile = File(exportDir, sanitizeFileName(fileNameRaw))
            FileOutputStream(outFile).use { out -> out.write(bytes) }
            shareFile(
                file = outFile,
                mimeType = mimeType,
                title = title,
                chooserTitle = chooserTitle
            )
            result.success(outFile.absolutePath)
        } catch (e: Exception) {
            result.error("file_export_error", e.message ?: "Error al exportar archivo", null)
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val sanitized = raw.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return sanitized.ifEmpty { "nota_clinica" }
    }

    private fun buildPdf(
        title: String,
        subtitle: String,
        sections: List<Map<String, Any?>>,
        fileName: String,
    ): File {
        val doc = PdfDocument()
        val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(18, 38, 63)
            textSize = 18f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val subtitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(90, 102, 118)
            textSize = 10.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        }
        val groupPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(18, 38, 63)
            textSize = 11.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val sectionPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(15, 98, 254)
            textSize = 11.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val bodyPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(30, 35, 42)
            textSize = 11f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        }
        val linePaint = Paint().apply {
            color = Color.rgb(215, 222, 232)
            strokeWidth = 1f
        }
        val accentLinePaint = Paint().apply {
            color = Color.rgb(15, 98, 254)
            strokeWidth = 1.5f
        }
        val tableBgPaint = Paint().apply {
            color = Color.rgb(247, 249, 252)
            style = Paint.Style.FILL
        }
        val tableBorderPaint = Paint().apply {
            color = Color.rgb(215, 222, 232)
            style = Paint.Style.STROKE
            strokeWidth = 1f
        }
        val footerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(130, 140, 152)
            textSize = 9f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        }

        var pageNumber = 1
        var page = doc.startPage(PdfDocument.PageInfo.Builder(pageWidth, pageHeight, pageNumber).create())
        var canvas = page.canvas
        var y = marginTop

        fun finishPage() {
            canvas.drawText("MedNexo · Página $pageNumber", marginX, pageHeight - 24f, footerPaint)
            doc.finishPage(page)
        }

        fun nextPage() {
            finishPage()
            pageNumber += 1
            page = doc.startPage(PdfDocument.PageInfo.Builder(pageWidth, pageHeight, pageNumber).create())
            canvas = page.canvas
            y = marginTop
        }

        fun drawWrapped(
            text: String,
            paint: TextPaint,
            extraBottom: Float,
            xOffset: Float = 0f,
            width: Int = contentWidth
        ) {
            val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, width)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(2f, 1.15f)
                .build()
            if (y + layout.height > pageHeight - marginBottom) {
                nextPage()
            }
            canvas.save()
            canvas.translate(marginX + xOffset, y)
            layout.draw(canvas)
            canvas.restore()
            y += layout.height + extraBottom
        }

        drawWrapped(title, titlePaint, 6f)
        if (subtitle.isNotEmpty()) {
            drawWrapped(subtitle, subtitlePaint, 10f)
        }
        canvas.drawLine(marginX, y, pageWidth - marginX, y, linePaint)
        y += 16f

        var lastGroup: String? = null
        for (sec in sections) {
            val label = (sec["label"] as? String)?.trim().orEmpty()
            val body = (sec["body"] as? String)?.trim().orEmpty()
            val sectionTitle = (sec["sectionTitle"] as? String)?.trim().orEmpty()
            val style = (sec["style"] as? String)?.trim().orEmpty()
            if (label.isEmpty() && body.isEmpty()) continue

            if (sectionTitle.isNotEmpty() && sectionTitle != lastGroup) {
                if (y > pageHeight - marginBottom - 60f) {
                    nextPage()
                }
                drawWrapped(sectionTitle.uppercase(), groupPaint, 3f)
                canvas.drawLine(marginX, y, pageWidth - marginX, y, accentLinePaint)
                y += 10f
                lastGroup = sectionTitle
            }

            if (y > pageHeight - marginBottom - 48f) {
                nextPage()
            }

            when (style) {
                "table" -> {
                    val labelWidth = 120
                    val gap = 12
                    val bodyWidth = contentWidth - labelWidth - gap - 16
                    val labelLayout = StaticLayout.Builder.obtain(label, 0, label.length, sectionPaint, labelWidth)
                        .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                        .setLineSpacing(2f, 1.15f)
                        .build()
                    val bodyLayout = StaticLayout.Builder.obtain(body, 0, body.length, bodyPaint, bodyWidth)
                        .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                        .setLineSpacing(2f, 1.15f)
                        .build()
                    val rowH = maxOf(labelLayout.height, bodyLayout.height) + 14f
                    if (y + rowH > pageHeight - marginBottom) {
                        nextPage()
                    }
                    canvas.drawRect(marginX, y, pageWidth - marginX, y + rowH, tableBgPaint)
                    canvas.drawRect(marginX, y, pageWidth - marginX, y + rowH, tableBorderPaint)
                    canvas.save()
                    canvas.translate(marginX + 8f, y + 7f)
                    labelLayout.draw(canvas)
                    canvas.restore()
                    canvas.save()
                    canvas.translate(marginX + 8f + labelWidth + gap, y + 7f)
                    bodyLayout.draw(canvas)
                    canvas.restore()
                    y += rowH + 8f
                }
                "bullets" -> {
                    if (label.isNotEmpty()) {
                        drawWrapped(label, sectionPaint, 4f)
                    }
                    val lines = body.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
                    for (line in lines) {
                        drawWrapped("•  $line", bodyPaint, 3f, xOffset = 8f, width = contentWidth - 8)
                    }
                    y += 10f
                }
                else -> {
                    if (label.isNotEmpty()) {
                        drawWrapped(label.uppercase(), sectionPaint, 4f)
                    }
                    if (body.isNotEmpty()) {
                        drawWrapped(body, bodyPaint, 14f)
                    }
                }
            }
        }

        finishPage()

        val exportDir = File(activity.cacheDir, "exports").apply { mkdirs() }
        val outFile = File(exportDir, fileName)
        FileOutputStream(outFile).use { out -> doc.writeTo(out) }
        doc.close()
        return outFile
    }

    private fun shareFile(
        file: File,
        mimeType: String,
        title: String,
        chooserTitle: String
    ) {
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, title)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(intent, chooserTitle))
    }
}
