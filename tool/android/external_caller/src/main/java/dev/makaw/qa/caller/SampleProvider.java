package dev.makaw.qa.caller;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.pdf.PdfDocument;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

/** Only immutable synthetic samples in this fixture's private cache. No user files. */
public final class SampleProvider extends ContentProvider {
    static final String AUTHORITY = "dev.makaw.qa.caller.sample";
    static final String MARKER = "EX1 synthetic harbour timetable";

    static String mime(String id) {
        switch (id) {
            case "txt": case "txt2": return "text/plain";
            case "rtf": return "application/rtf";
            case "text-rtf": return "text/rtf";
            case "png": return "image/png";
            case "svg": return "image/svg+xml";
            case "pdf": case "bad-pdf": return "application/pdf";
            case "wav": return "audio/wav";
            default: throw new IllegalArgumentException("Not a fixture");
        }
    }
    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri uri) { return mime(uri.getLastPathSegment()); }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) {
        getType(uri);
        String[] cols = projection == null ? new String[]{OpenableColumns.DISPLAY_NAME} : projection;
        MatrixCursor rows = new MatrixCursor(cols);
        Object[] values = new Object[cols.length];
        for (int i = 0; i < cols.length; i++) if (OpenableColumns.DISPLAY_NAME.equals(cols[i])) values[i] = "EX1 attachment";
        rows.addRow(values);
        return rows;
    }
    @Override public synchronized ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        String id = uri.getLastPathSegment(); mime(id);
        if (!"r".equals(mode)) throw new FileNotFoundException("Read only");
        File file = new File(getContext().getCacheDir(), "fixture-" + id);
        if (!file.isFile()) {
            try (FileOutputStream out = new FileOutputStream(file)) {
                if (id.equals("pdf")) {
                    PdfDocument doc = new PdfDocument();
                    try {
                        PdfDocument.Page page = doc.startPage(new PdfDocument.PageInfo.Builder(400, 500, 1).create());
                        page.getCanvas().drawText(MARKER, 20, 50, new Paint(Paint.ANTI_ALIAS_FLAG));
                        doc.finishPage(page); doc.writeTo(out);
                    } finally { doc.close(); }
                } else if (id.equals("png")) {
                    Bitmap bmp = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888);
                    bmp.eraseColor(Color.CYAN); bmp.compress(Bitmap.CompressFormat.PNG, 100, out); bmp.recycle();
                } else if (id.equals("wav")) {
                    // Ten seconds of silence, PCM16 mono. No audible disturbance.
                    int bytes=160000;
                    ByteBuffer header=ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN);
                    header.put("RIFF".getBytes(StandardCharsets.US_ASCII)).putInt(36+bytes).put("WAVEfmt ".getBytes(StandardCharsets.US_ASCII)).putInt(16).putShort((short)1).putShort((short)1).putInt(8000).putInt(16000).putShort((short)2).putShort((short)16).put("data".getBytes(StandardCharsets.US_ASCII)).putInt(bytes);
                    out.write(header.array()); out.write(new byte[bytes]);
                } else {
                    String text = MARKER + " — " + id;
                    if (id.endsWith("rtf")) text = "{\\rtf1\\ansi " + MARKER + "}";
                    if (id.equals("svg")) text = "<svg xmlns='http://www.w3.org/2000/svg' width='64' height='64'><circle cx='32' cy='32' r='28' fill='cyan'/></svg>";
                    out.write(text.getBytes(StandardCharsets.UTF_8));
                }
            } catch (IOException e) { file.delete(); throw new FileNotFoundException("Fixture creation failed"); }
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public Uri insert(Uri u, ContentValues v) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri u, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
}
