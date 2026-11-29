package dev.makaw.qa.caller;

import android.app.Activity;
import android.content.ClipData;
import android.content.ComponentName;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.UUID;

/** A real caller Activity. No storage, network or messaging permissions. */
public final class CallerActivity extends Activity {
    private static final String QA = "com.hexadigitall.makaw.qa.ex1";
    private static final String PRODUCTION = "com.hexadigitall.makaw";
    private TextView instructions;
    private boolean chooserOnly, signedCandidate;
    private String conversation;
    private EditText draft;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        conversation = state == null ? UUID.randomUUID().toString().substring(0, 8) : state.getString("screen");
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        TextView marker = new TextView(this);
        marker.setText("Fixture conversation " + conversation + " · task " + getTaskId());
        layout.addView(marker);
        draft = new EditText(this);
        draft.setHint("Enter a synthetic draft to verify Back");
        if (state != null) draft.setText(state.getString("draft"));
        chooserOnly = getIntent().getBooleanExtra("chooserOnly", false);
        signedCandidate = getIntent().getBooleanExtra("signedCandidate", false);
        String requested = getIntent().getStringExtra("sample");
        String sample = requested == null ? "txt" : requested;
        if (state == null) draft.setText("EX1 draft " + conversation);
        layout.addView(draft);
        instructions = new TextView(this);
        layout.addView(instructions);
        String mime;
        try { mime = SampleProvider.mime(sample); }
        catch (IllegalArgumentException unknown) { finish(); return; }
        Button fixture = new Button(this);
        fixture.setText("View fixture " + sample);
        fixture.setOnClickListener(v -> choose(Uri.parse("content://" + SampleProvider.AUTHORITY + "/" + sample), mime));
        layout.addView(fixture);
        Button pick = new Button(this);
        pick.setText("Open synthetic attachment with…");
        pick.setOnClickListener(v -> startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"), 1));
        layout.addView(pick);
        setContentView(layout);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request != 1 || result != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        choose(uri, getContentResolver().getType(uri));
    }

    @Override protected void onResume() {
        super.onResume();
        if (instructions == null) return;
        if (chooserOnly) {
            instructions.setText("Chooser check only. Tap View fixture, then cancel with Back. No Makaw viewer is being tested.");
        } else if (signedCandidate) {
            instructions.setText("Signed-candidate test. Use only a clean, authorized test installation. Open a fixture, select the verified Makaw candidate, then press Back to this draft.");
        } else {
            boolean installed;
            try { getPackageManager().getApplicationInfo(QA, 0); installed = true; }
            catch (PackageManager.NameNotFoundException e) { installed = false; }
            instructions.setText(installed ? "Ready. Tap View fixture, choose Makaw EX1 QA, read the attachment, then press Back to this draft."
                : "Waiting for the separate Makaw EX1 QA viewer to be installed. This caller cannot install it. Do not choose regular Makaw.");
        }
    }

    private void choose(Uri uri, String mime) {
        Intent view = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime);
        view.setClipData(ClipData.newRawUri("synthetic attachment", uri));
        view.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        // The delivered VIEW stays implicit. The package-restricted copy is only
        // a preflight; never point a user at production when the QA APK is absent.
        String target = signedCandidate ? PRODUCTION : QA;
        if (!chooserOnly && getPackageManager().resolveActivity(new Intent(view).setPackage(target),
                PackageManager.MATCH_DEFAULT_ONLY) == null) {
            instructions.setText(signedCandidate ? "No signed candidate handles this attachment. No viewer was opened."
                : "Makaw EX1 QA is missing or cannot open this type. No viewer was opened; install/check the QA APK first.");
            return;
        }
        Intent chooser = Intent.createChooser(view, chooserOnly ? "Chooser check — press Back" : "Choose the viewer under test");
        ArrayList<ComponentName> excluded = new ArrayList<>();
        for (String pkg : new String[]{PRODUCTION, QA}) {
            if (!chooserOnly && target.equals(pkg)) continue;
            for (ResolveInfo info : getPackageManager().queryIntentActivities(new Intent(view).setPackage(pkg), PackageManager.MATCH_DEFAULT_ONLY)) {
                excluded.add(new ComponentName(info.activityInfo.packageName, info.activityInfo.name));
            }
        }
        chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, excluded.toArray(new ComponentName[0]));
        startActivity(chooser);
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putString("screen", conversation);
        out.putString("draft", draft.getText().toString());
    }
}
