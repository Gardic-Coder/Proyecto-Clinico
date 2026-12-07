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
 * Genera un documento PDF A4 multipágina nativo usando [PdfDocument] (cero
 * dependencias externas) y abre la hoja de compartir/guardar de Android.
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
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "exportAndSharePdf") {
            result.notImplemented()
            return
        }

        val title = call.argument<String>("title")?.trim().orEmpty().ifEmpty { "Nota clínica" }
        val subtitle = call.argument<String>("subtitle")?.trim().orEmpty()
        val fileNameRaw = call.argument<String>("fileName")?.trim().orEmpty().ifEmpty { "nota_clinica.pdf" }
        val fileName = if (fileNameRaw.endsWith(".pdf")) fileNameRaw else "$fileNameRaw.pdf"
        @Suppress("UNCHECKED_CAST")
        val sections = call.argument<List<Map<String, Any?>>>("sections") ?: emptyList()

        try {
            val outFile = buildPdf(
                title = title,
                subtitle = subtitle,
                sections = sections,
                fileName = fileName.replace(Regex("[^A-Za-z0-9._-]"), "_")
            )
            sharePdf(outFile, title)
            result.success(outFile.absolutePath)
        } catch (e: Exception) {
            result.error("pdf_export_error", e.message ?: "Error al generar PDF", null)
        }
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
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val subtitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(90, 102, 118)
            textSize = 10.5f
        }
        val sectionPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(15, 98, 254)
            textSize = 12f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val bodyPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(30, 35, 42)
            textSize = 11f
        }
        val linePaint = Paint().apply {
            color = Color.rgb(215, 222, 232)
            strokeWidth = 1f
        }
        val footerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(130, 140, 152)
            textSize = 9f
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

        fun drawWrapped(text: String, paint: TextPaint, extraBottom: Float) {
            val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, contentWidth)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(2f, 1.15f)
                .build()
            if (y + layout.height > pageHeight - marginBottom) {
                nextPage()
            }
            canvas.save()
            canvas.translate(marginX, y)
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

        for (sec in sections) {
            val label = (sec["label"] as? String)?.trim().orEmpty()
            val body = (sec["body"] as? String)?.trim().orEmpty()
            if (label.isEmpty() && body.isEmpty()) continue
            if (y > pageHeight - marginBottom - 48f) {
                nextPage()
            }
            if (label.isNotEmpty()) {
                drawWrapped(label, sectionPaint, 4f)
            }
            if (body.isNotEmpty()) {
                drawWrapped(body, bodyPaint, 14f)
            }
        }

        finishPage()

        val exportDir = File(activity.cacheDir, "exports").apply { mkdirs() }
        val outFile = File(exportDir, fileName)
        FileOutputStream(outFile).use { out -> doc.writeTo(out) }
        doc.close()
        return outFile
    }

    private fun sharePdf(file: File, title: String) {
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "application/pdf"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, title)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(intent, "Exportar nota en PDF"))
    }
}
