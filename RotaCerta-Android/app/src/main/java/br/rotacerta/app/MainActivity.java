package br.rotacerta.app;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.provider.MediaStore;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import androidx.core.content.FileProvider;
import androidx.webkit.WebViewAssetLoader;

import java.io.File;
import java.io.IOException;

/**
 * Rota Certa: abre o app (assets/index.html) numa WebView,
 * entrega fotos da câmera para o leitor de etiquetas e
 * abre Google Maps / Waze nos apps do celular.
 */
public class MainActivity extends Activity {

    private static final int REQ_FOTO = 1001;
    private static final String HOST = "appassets.androidplatform.net";

    private WebView web;
    private ValueCallback<Uri[]> fileCallback;
    private Uri fotoUri;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        web = new WebView(this);
        setContentView(web);

        final WebViewAssetLoader loader = new WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
                .build();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(false);
        s.setSupportMultipleWindows(false);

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
                // Links do Google Maps e Waze abrem nos próprios apps (ou no navegador).
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, uri));
                } catch (Exception ignored) {
                }
                return true;
            }
        });

        web.setWebChromeClient(new WebChromeClient() {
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
}
