package br.rotacerta.app;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.provider.MediaStore;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.speech.tts.TextToSpeech;
import android.view.WindowManager;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import androidx.core.content.FileProvider;
import androidx.webkit.WebViewAssetLoader;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.ArrayList;
import java.util.Locale;

/**
 * Rota Certa (Impercap Saunas): abre o app (assets/index.html) numa WebView e
 * oferece ao JavaScript, pelo objeto window.RotaNative: voz (TTS), comando de voz,
 * vibração e tela sempre ligada. Também libera GPS, câmera e links externos.
 */
public class MainActivity extends Activity {

    private static final int REQ_FOTO = 1001;
    private static final int REQ_LOC = 1002;
    private static final int REQ_MIC = 1003;
    private static final String HOST = "appassets.androidplatform.net";

    private WebView web;
    private ValueCallback<Uri[]> fileCallback;
    private Uri fotoUri;

    private GeolocationPermissions.Callback geoCallback;
    private String geoOrigin;

    private TextToSpeech tts;
    private boolean ttsReady = false;
    private SpeechRecognizer recognizer;
    private String pendingListenLang;
    private final ExecutorService rede = Executors.newFixedThreadPool(6);

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        web = new WebView(this);
        setContentView(web);

        // Android 15+ desenha atras das barras do sistema: afasta o conteudo delas e do teclado.
        if (Build.VERSION.SDK_INT >= 30) {
            web.setOnApplyWindowInsetsListener((v, ins) -> {
                android.graphics.Insets b = ins.getInsets(
                        android.view.WindowInsets.Type.systemBars()
                        | android.view.WindowInsets.Type.displayCutout()
                        | android.view.WindowInsets.Type.ime());
                v.setPadding(b.left, b.top, b.right, b.bottom);
                return android.view.WindowInsets.CONSUMED;
            });
        }

        tts = new TextToSpeech(this, status -> ttsReady = (status == TextToSpeech.SUCCESS));

        final WebViewAssetLoader loader = new WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
                .build();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setGeolocationEnabled(true);
        s.setAllowFileAccess(false);
        s.setSupportMultipleWindows(false);
        s.setMediaPlaybackRequiresUserGesture(false);

        web.addJavascriptInterface(new Ponte(), "RotaNative");

        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                return loader.shouldInterceptRequest(request.getUrl());
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (HOST.equals(uri.getHost())) {
                    return false;
                }
                // Google Maps, Waze, WhatsApp, telefone e SMS abrem nos apps do celular.
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, uri));
                } catch (Exception ignored) {
                }
                return true;
            }
        });

        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
                if (temPermissao(Manifest.permission.ACCESS_FINE_LOCATION)) {
                    callback.invoke(origin, true, false);
                } else {
                    geoOrigin = origin;
                    geoCallback = callback;
                    requestPermissions(new String[]{
                            Manifest.permission.ACCESS_FINE_LOCATION,
                            Manifest.permission.ACCESS_COARSE_LOCATION}, REQ_LOC);
                }
            }

            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback,
                                             FileChooserParams params) {
                if (fileCallback != null) {
                    fileCallback.onReceiveValue(null);
                }
                fileCallback = callback;

                Intent camera = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
                fotoUri = null;
                try {
                    File foto = File.createTempFile("etiqueta_", ".jpg", getCacheDir());
                    fotoUri = FileProvider.getUriForFile(MainActivity.this,
                            getPackageName() + ".fileprovider", foto);
                    camera.putExtra(MediaStore.EXTRA_OUTPUT, fotoUri);
                    camera.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                            | Intent.FLAG_GRANT_READ_URI_PERMISSION);
                } catch (IOException e) {
                    camera = null;
                }

                Intent galeria = new Intent(Intent.ACTION_GET_CONTENT);
                galeria.addCategory(Intent.CATEGORY_OPENABLE);
                galeria.setType("image/*");

                Intent abrir;
                if (camera != null && params.isCaptureEnabled()) {
                    abrir = camera;
                } else {
                    abrir = Intent.createChooser(galeria, "Foto da etiqueta");
                    if (camera != null) {
                        abrir.putExtra(Intent.EXTRA_INITIAL_INTENTS, new Intent[]{camera});
                    }
                }

                try {
                    startActivityForResult(abrir, REQ_FOTO);
                } catch (Exception e) {
                    fileCallback = null;
                    return false;
                }
                return true;
            }
        });

        if (savedInstanceState != null) {
            web.restoreState(savedInstanceState);
        } else {
            web.loadUrl("https://" + HOST + "/assets/index.html");
        }
    }

    private boolean temPermissao(String p) {
        return checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED;
    }

    private void js(final String code) {
        runOnUiThread(() -> web.evaluateJavascript(code, null));
    }

    /** Métodos chamados pelo JavaScript da página (window.RotaNative). */
    private class Ponte {
        /** Versao de loja (release): a atualizacao vem pela Play Store. */
        @JavascriptInterface
        public boolean isStore() {
            return (getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0;
        }

        @JavascriptInterface
        public boolean isNative() {
            return true;
        }

        @JavascriptInterface
        public void speak(final String texto, final String lang) {
            runOnUiThread(() -> {
                if (!ttsReady || tts == null) return;
                try {
                    tts.setLanguage(Locale.forLanguageTag(lang));
                } catch (Exception ignored) {
                }
                tts.speak(texto, TextToSpeech.QUEUE_FLUSH, null, "rotacerta");
            });
        }

        @JavascriptInterface
        public void vibrate(String padrao) {
            try {
                String[] partes = padrao.split(",");
                long[] tempos = new long[partes.length + 1];
                tempos[0] = 0;
                for (int i = 0; i < partes.length; i++) {
                    tempos[i + 1] = Long.parseLong(partes[i].trim());
                }
                Vibrator v = (Vibrator) getSystemService(VIBRATOR_SERVICE);
                if (v == null || !v.hasVibrator()) return;
                if (Build.VERSION.SDK_INT >= 26) {
                    v.vibrate(VibrationEffect.createWaveform(tempos, -1));
                } else {
                    v.vibrate(tempos, -1);
                }
            } catch (Exception ignored) {
            }
        }

        @JavascriptInterface
        public void keepOn(final boolean ligada) {
            runOnUiThread(() -> {
                if (ligada) {
                    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                } else {
                    getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                }
            });
        }

        @JavascriptInterface
        public void listen(final String lang) {
            runOnUiThread(() -> iniciarEscuta(lang));
        }

        /** Lê um trecho do arquivo de mapa hospedado (mapa offline) e devolve em base64. */
        @JavascriptInterface
        public void fetchRange(final String id, final String url, final double offset, final double length) {
            rede.execute(() -> {
                try {
                    byte[] dados = baixarFaixa(url, (long) offset, (long) length);
                    String b64 = android.util.Base64.encodeToString(dados, android.util.Base64.NO_WRAP);
                    js("window.__rng&&window.__rng(" + JSONObject.quote(id) + "," + JSONObject.quote(b64) + ")");
                } catch (Exception e) {
                    js("window.__rng&&window.__rng(" + JSONObject.quote(id) + ",null," + JSONObject.quote(String.valueOf(e.getMessage())) + ")");
                }
            });
        }

        @JavascriptInterface
        public void stopListen() {
            runOnUiThread(() -> {
                if (recognizer != null) {
                    try {
                        recognizer.cancel();
                    } catch (Exception ignored) {
                    }
                }
            });
        }
    }

    private void iniciarEscuta(String lang) {
        if (!temPermissao(Manifest.permission.RECORD_AUDIO)) {
            pendingListenLang = lang;
            requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, REQ_MIC);
            return;
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            js("window.__voiceErr&&window.__voiceErr('unavailable')");
            return;
        }
        if (recognizer == null) {
            recognizer = SpeechRecognizer.createSpeechRecognizer(this);
            recognizer.setRecognitionListener(new RecognitionListener() {
                @Override public void onReadyForSpeech(Bundle params) { }
                @Override public void onBeginningOfSpeech() { }
                @Override public void onRmsChanged(float rmsdB) { }
                @Override public void onBufferReceived(byte[] buffer) { }
                @Override public void onEndOfSpeech() { }
                @Override public void onPartialResults(Bundle partialResults) { }
                @Override public void onEvent(int eventType, Bundle params) { }

                @Override
                public void onError(int error) {
                    String code;
                    if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) code = "permission";
                    else if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY) code = "busy";
                    else code = "err" + error;
                    js("window.__voiceErr&&window.__voiceErr(" + JSONObject.quote(code) + ")");
                }

                @Override
                public void onResults(Bundle results) {
                    ArrayList<String> lista = results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
                    String texto = "";
                    if (lista != null && !lista.isEmpty()) {
                        texto = android.text.TextUtils.join(" | ", lista);
                    }
                    js("window.__voice&&window.__voice(" + JSONObject.quote(texto) + ")");
                }
            });
        }
        Intent i = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
        i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
        i.putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang);
        i.putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3);
        try {
            recognizer.startListening(i);
        } catch (Exception e) {
            js("window.__voiceErr&&window.__voiceErr('unavailable')");
        }
    }

    private byte[] baixarFaixa(String endereco, long inicio, long tamanho) throws IOException {
        String atual = endereco;
        for (int i = 0; i < 6; i++) {
            HttpURLConnection c = (HttpURLConnection) new URL(atual).openConnection();
            c.setInstanceFollowRedirects(false);
            c.setConnectTimeout(15000);
            c.setReadTimeout(30000);
            c.setRequestProperty("Range", "bytes=" + inicio + "-" + (inicio + tamanho - 1));
            c.setRequestProperty("User-Agent", "RotaCerta/2.2 (Impercap Saunas)");
            int code = c.getResponseCode();
            if (code >= 300 && code < 400) {
                String destino = c.getHeaderField("Location");
                c.disconnect();
                if (destino == null) throw new IOException("redirect sem destino");
                atual = new URL(new URL(atual), destino).toString();
                continue;
            }
            if (code != 206 && code != 200) {
                c.disconnect();
                throw new IOException("http " + code);
            }
            if (code == 200 && inicio > 0) {
                c.disconnect();
                throw new IOException("servidor sem suporte a faixas");
            }
            InputStream in = c.getInputStream();
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) != -1) {
                out.write(buf, 0, n);
                if (out.size() >= tamanho) break;
            }
            in.close();
            c.disconnect();
            byte[] tudo = out.toByteArray();
            if (tudo.length > tamanho) {
                byte[] cortado = new byte[(int) tamanho];
                System.arraycopy(tudo, 0, cortado, 0, (int) tamanho);
                return cortado;
            }
            return tudo;
        }
        throw new IOException("muitos redirecionamentos");
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        boolean ok = grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
        if (requestCode == REQ_LOC && geoCallback != null) {
            geoCallback.invoke(geoOrigin, ok, false);
            geoCallback = null;
        } else if (requestCode == REQ_MIC) {
            if (ok && pendingListenLang != null) {
                iniciarEscuta(pendingListenLang);
            } else {
                js("window.__voiceErr&&window.__voiceErr('permission')");
            }
            pendingListenLang = null;
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQ_FOTO || fileCallback == null) {
            return;
        }
        Uri[] resultado = null;
        if (resultCode == RESULT_OK) {
            if (data != null && data.getData() != null) {
                resultado = new Uri[]{data.getData()};
            } else if (fotoUri != null) {
                resultado = new Uri[]{fotoUri};
            }
        }
        fileCallback.onReceiveValue(resultado);
        fileCallback = null;
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        web.saveState(outState);
    }

    @Override
    public void onBackPressed() {
        if (web.canGoBack()) {
            web.goBack();
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onDestroy() {
        if (tts != null) {
            tts.shutdown();
        }
        if (recognizer != null) {
            recognizer.destroy();
        }
        rede.shutdownNow();
        super.onDestroy();
    }
}
