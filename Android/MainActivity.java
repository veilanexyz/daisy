package org.daisyjournal.daisy;

import android.app.Activity;
import android.os.Bundle;
import android.view.*;
import android.webkit.*;
import java.io.*;
import java.util.concurrent.*;
import java.net.Socket;
import org.json.JSONObject;

public final class MainActivity extends Activity {
    private static final String ORIGIN="https://appassets.androidplatform.net/";
    private WebView view;
    private Socket active;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private Vault vault;
    private boolean destroyed;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        view=new WebView(this);
        setContentView(view);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        view.setOnApplyWindowInsetsListener((v,insets)->{
            v.setPadding(insets.getSystemWindowInsetLeft(),insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(),insets.getSystemWindowInsetBottom());
            return insets.consumeSystemWindowInsets();
        });
        WebSettings settings=view.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setDomStorageEnabled(true);
        settings.setJavaScriptEnabled(true);
        view.setWebViewClient(new WebViewClient(){
            @Override public boolean shouldOverrideUrlLoading(WebView w,WebResourceRequest request){return true;}
            @Override public WebResourceResponse shouldInterceptRequest(WebView w,WebResourceRequest request){
                String url=request.getUrl().toString();
                if(url.startsWith(ORIGIN)){
                    String name=url.substring(ORIGIN.length());
                    if(name.matches("(index[.]html|style[.]css|app[.]js|data[.]js|cat[.]png|daisy[.]png)")){
                        String mime=name.endsWith(".js")?"text/javascript":name.endsWith(".png")?"image/png":
                            name.endsWith(".css")?"text/css":"text/html";
                        try{return new WebResourceResponse(mime,"UTF-8",getAssets().open(name));}
                        catch(IOException ignored){}
                    }
                }
                return new WebResourceResponse("text/plain","UTF-8",null);
            }
        });
        view.addJavascriptInterface(new Bridge(),"DaisyLink");
        view.loadUrl(ORIGIN+"index.html");
    }
    private void stopLink(){
        if(active!=null)try{active.close();}catch(IOException ignored){}
        active=null;
    }
    private void reply(JSONObject result){
        if(!destroyed&&ORIGIN.concat("index.html").equals(view.getUrl()))
            view.evaluateJavascript("receiveLink(JSON.parse("+JSONObject.quote(result.toString())+"))",null);
    }
    public final class Bridge {
        @JavascriptInterface public void send(String raw){
            runOnUiThread(()->{
                if(destroyed||!ORIGIN.concat("index.html").equals(view.getUrl()))return;
                try {
                    JSONObject msg=new JSONObject(raw);
                    String action=msg.getString("action");
                    if(!action.equals("db"))stopLink();
                    if(action.equals("cancel"))return;
                    Socket socket=action.equals("join")?new Socket():null;
                    if(socket!=null)active=socket;
                    JSONObject result=new JSONObject().put("ticket",msg.getString("ticket"));
                    worker.execute(()->{
                        try(Socket connection=socket){
                            if(vault==null)vault=new Vault(getApplicationContext());
                            if(connection==null)result.put("value",vault.request(msg));
                            else{
                                Link.exchange(connection,msg.getString("code"),vault);
                                result.put("ok",true);
                            }
                        }catch(Exception e){try{result.put("error",true);}catch(Exception ignored){}}
                        runOnUiThread(()->{
                            if(socket!=null){
                                if(active!=socket)return;
                                active=null;
                            }
                            reply(result);
                        });
                    });
                }catch(Exception ignored){}
            });
        }
    }
    @Override protected void onPause(){
        view.evaluateJavascript("window.flushDraft && window.flushDraft()",null);
        super.onPause();
    }
    @Override protected void onDestroy(){
        destroyed=true;
        stopLink();
        worker.execute(()->{if(vault!=null)vault.close();});
        worker.shutdown();
        view.removeJavascriptInterface("DaisyLink");
        view.destroy();
        super.onDestroy();
    }
}
