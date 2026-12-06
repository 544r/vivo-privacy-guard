package cn.local.vivoguard;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.Menu;
import android.view.View;
import android.widget.*;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    // A recreated page queues its read after an outstanding write.
    private static final ExecutorService WORK = Executors.newSingleThreadExecutor();
    private static GuardState lastKnown;
    private final Map<String,CompoundButton> switches = new LinkedHashMap<>();
    private final Map<String,CompoundButton> optionSwitches = new LinkedHashMap<>();
    private final List<View> optionLinks = new ArrayList<>();
    private final int ink = Color.rgb(28,42,37), green = Color.rgb(17,122,101);
    private final int muted = Color.rgb(98,112,105), paper = Color.rgb(244,246,243);
    private final int amber = Color.rgb(153,100,24);
    private RootClient root;
    private GuardState state;
    private LinearLayout content;
    private TextView statusTitle, statusText, statusDot, menuButton;
    private ProgressBar progress;
    private Button setupButton;
    private boolean busy, rendering, connected, statusFresh;
    private long lastRefresh, lastOperationMs;
    private String lastError = "";
    private String problemTitle, problemText;
    private Runnable setupAction;
    private interface Operation { String run() throws Exception; }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        root = new RootClient(this); state = lastKnown;
        LinearLayout outer = new LinearLayout(this);
        outer.setOrientation(LinearLayout.VERTICAL); outer.setBackgroundColor(paper);
        outer.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        ScrollView scroll = new ScrollView(this); scroll.setFillViewport(true);
        outer.addView(scroll, new LinearLayout.LayoutParams(-1,-1));
        content = new LinearLayout(this); content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(dp(22),dp(14),dp(22),dp(24)); scroll.addView(content);
        LinearLayout titleRow = new LinearLayout(this); titleRow.setGravity(Gravity.CENTER_VERTICAL);
        titleRow.addView(text("守卫工具箱",25,ink,true),new LinearLayout.LayoutParams(0,-2,1));
        menuButton = text("⋮",28,muted,true); menuButton.setGravity(Gravity.CENTER);
        menuButton.setContentDescription("管理");
        menuButton.setBackgroundResource(android.R.drawable.list_selector_background);
        menuButton.setOnClickListener(v -> showMenu());
        titleRow.addView(menuButton,new LinearLayout.LayoutParams(dp(48),dp(48)));content.addView(titleRow);
        LinearLayout status = card(Color.rgb(230,241,234));
        LinearLayout statusLine = new LinearLayout(this);statusLine.setGravity(Gravity.CENTER_VERTICAL);
        statusDot = text("●",13,green,false);statusLine.addView(statusDot,new LinearLayout.LayoutParams(dp(24),-2));
        statusTitle = text("正在读取…",18,ink,true);statusLine.addView(statusTitle);status.addView(statusLine);
        statusText = text("",13,muted,false);status.addView(statusText);
        progress = new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        progress.setIndeterminate(true);progress.setIndeterminateTintList(ColorStateList.valueOf(green));
        LinearLayout.LayoutParams bar = new LinearLayout.LayoutParams(-1,dp(3));bar.topMargin=dp(8);status.addView(progress,bar);
        setupButton = new Button(this);setupButton.setTextColor(green);setupButton.setAllCaps(false);
        setupButton.setOnClickListener(v -> { if(setupAction!=null)setupAction.run(); });
        status.addView(setupButton,new LinearLayout.LayoutParams(-1,-2));
        feature("MASTER_ENABLE","隐私守卫","减少统计、广告和日志上报", "隐私选项", () -> showOptions(true));
        feature("UPDATE_PAUSE","更新暂停","暂停系统和参数更新检查",null,null);
        feature("SCAN_ENABLE","扫描守卫","关闭所选的 i管家扫描功能", "扫描选项", () -> showOptions(false));
        TextView foot = text("开关自动保存，切换后生效",12,muted,false);foot.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams fp = new LinearLayout.LayoutParams(-1,-2);fp.topMargin=dp(18);content.addView(foot,fp);
        setContentView(outer);outer.requestApplyInsets();render();
        if(getPreferences(0).getBoolean("connected_before",false))connect();
    }
    private int dp(int value) { return (int)(value*getResources().getDisplayMetrics().density+.5f); }
    private TextView text(String value,int size,int color,boolean bold) {
        TextView v = new TextView(this);v.setText(value);v.setTextSize(size);v.setTextColor(color);
        v.setLineSpacing(dp(3),1);v.setPadding(0,dp(3),0,dp(3));
        if(bold)v.setTypeface(Typeface.DEFAULT,Typeface.BOLD);return v;
    }
    private LinearLayout card(int color) {
        LinearLayout v = new LinearLayout(this);v.setOrientation(LinearLayout.VERTICAL);v.setPadding(dp(18),dp(16),dp(18),dp(14));
        GradientDrawable bg = new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(18));v.setBackground(bg);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(14);content.addView(v,p);return v;
    }
    private void feature(String key,String title,String description,String options,Runnable action) {
        LinearLayout card=card(Color.WHITE);
        LinearLayout row=new LinearLayout(this);row.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout labels=new LinearLayout(this);labels.setOrientation(LinearLayout.VERTICAL);
        labels.addView(text(title,19,ink,true));labels.addView(text(description,13,muted,false));row.addView(labels,new LinearLayout.LayoutParams(0,-2,1));
        Switch toggle=new Switch(this);toggle.setContentDescription(title);toggle.setShowText(false);toggle.setMinimumHeight(dp(48));toggle.setPadding(dp(16),0,0,0);
        toggle.setOnCheckedChangeListener((button,enabled)->{if(!rendering)change(key,enabled);});switches.put(key,toggle);
        row.addView(toggle,new LinearLayout.LayoutParams(-2,dp(52)));card.addView(row);
        if(options!=null){
            TextView link=text(options+"  ›",13,green,false);link.setGravity(Gravity.CENTER_VERTICAL);link.setMinHeight(dp(44));
            link.setBackgroundResource(android.R.drawable.list_selector_background);link.setOnClickListener(v->action.run());optionLinks.add(link);
            card.addView(link,new LinearLayout.LayoutParams(-1,-2));
        }
    }
    private void render() {
        rendering=true;
        for(Map.Entry<String,CompoundButton> e:switches.entrySet())e.getValue().setChecked(state!=null&&state.enabled(e.getKey()));
        for(Map.Entry<String,CompoundButton> e:optionSwitches.entrySet())e.getValue().setChecked(state!=null&&state.enabled(e.getKey()));
        rendering=false;setupAction=null;setupButton.setVisibility(View.GONE);statusDot.setTextColor(green);
        if(problemTitle!=null){
            statusTitle.setText(problemTitle);statusText.setText(problemText);statusDot.setTextColor(amber);
            showStatusAction("重试",connected?this::refresh:this::connect);
        }else if(!connected){
            statusTitle.setText("先连接手机权限");statusText.setText("首次使用需要允许 root 权限。");showStatusAction("连接",this::connect);
        }else if(!state.active()){
            statusTitle.setText("尚未开启");statusText.setText(state.hasLegacy()?"已读取原来的设置，开始后自动接管。":"开始后，就能直接用三个开关控制。");showStatusAction("开始使用",this::startUsing);
        }else if(!state.healthy()){
            statusDot.setTextColor(amber);
            if(!"ok".equals(state.status.get("CHECK"))){statusTitle.setText("有设置尚未生效");statusText.setText("可以点修复，重新应用当前设置。");}
            else{statusTitle.setText("设置已生效，维护需恢复");statusText.setText("修复后会继续自动维护。");}
            showStatusAction("修复",this::repair);
        }else if(state.allOff()){
            statusTitle.setText("三个功能均已关闭");statusText.setText("需要时打开对应开关。");
        }else{statusTitle.setText("运行正常");statusText.setText("当前设置已生效");}
        updateEnabled();
    }
    private void showStatusAction(String label,Runnable action){setupAction=action;setupButton.setText(label);setupButton.setVisibility(View.VISIBLE);}
    private void updateEnabled(){
        boolean canEdit=!busy&&connected&&statusFresh&&state!=null&&state.active();
        for(CompoundButton v:switches.values())v.setEnabled(canEdit);
        for(CompoundButton v:optionSwitches.values())v.setEnabled(canEdit);
        for(View link:optionLinks)link.setEnabled(canEdit);
        menuButton.setEnabled(!busy);setupButton.setEnabled(!busy);progress.setVisibility(busy?View.VISIBLE:View.GONE);
        if(busy)setupButton.setVisibility(View.GONE);
    }
    private void connect(){operate("正在读取…",()->{root.connect();return null;});}
    private void refresh(){operate("正在检查…",()->null);}
    private void repair(){operate("正在修复…",()->root.action("repair"));}
    private void change(String key,boolean value){
        if(busy||!connected||!statusFresh||state==null||!state.active()){render();return;}
        Map<String,Boolean> selection=state.change(key,value);operate("正在应用…",()->root.apply(selection));
    }
    private void operate(String message,Operation operation){
        if(busy)return;
        busy=true;problemTitle=null;problemText=null;statusTitle.setText(message);statusText.setText("完成后会自动显示实际结果。");updateEnabled();
        final long started=SystemClock.elapsedRealtime();
        WORK.execute(()->{
            String error=null;GuardState readback=null;
            try{
                String response=operation.run();
                if(response!=null)readback=GuardState.read(RootClient.parse(response));
            }catch(Exception e){error=errorText(e);}
            // Successful changes return their actual readback under the same
            // backend lock. Refreshes and failed changes still query afresh.
            if(readback==null)try{readback=GuardState.read(RootClient.parse(root.action("status")));}catch(Exception e){if(error==null)error=errorText(e);}
            final GuardState observed=readback;final String problem=error;
            runOnUiThread(()->{
                if(isDestroyed())return;
                lastOperationMs=SystemClock.elapsedRealtime()-started;
                busy=false;statusFresh=observed!=null;
                if(observed!=null){state=observed;lastKnown=observed;connected=true;lastRefresh=SystemClock.elapsedRealtime();getPreferences(0).edit().putBoolean("connected_before",true).apply();}
                if(problem!=null){
                    lastError=problem;
                    if(observed==null){problemTitle=connected?"暂时无法确认状态":"连接未成功";problemText=connected?"暂时无法读取手机状态，请重试。":"请在 KernelSU 中允许 root 权限后重试。";}
                    else{problemTitle="这次操作未完成";problemText="开关已按手机保存的设置刷新，可在管理中查看详情。";}
                }else lastError="";
                render();
            });
        });
    }
    private String errorText(Exception e){return e.getMessage()==null?e.getClass().getSimpleName():e.getMessage();}
    private void startUsing(){
        if(state==null)return;
        final Map<String,Boolean> selection=state.selection();
        String message="隐私守卫："+(state.enabled("MASTER_ENABLE")?"开启":"关闭")+"\n更新暂停："+(state.enabled("UPDATE_PAUSE")?"开启":"关闭")+"\n扫描守卫："+(state.enabled("SCAN_ENABLE")?"开启":"关闭");
        if(state.hasLegacy())message+="\n\n旧模块会移入恢复备份。扫描旧模块没有原始记录，它禁用过的组件关闭后恢复为系统默认。";
        confirm("按这些设置开始使用",message,()->operate("正在启用…",()->root.apply(selection)));
    }
    private void showOptions(boolean privacy){
        if(busy||state==null||!state.active())return;
        String[][] items=privacy?new String[][]{
            {"ENABLE_STSDK","基础统计"},{"ENABLE_VCODE","VCode 统计"},{"ENABLE_AD","广告请求和统计"},
            {"ENABLE_INSTALL_STATS","安装统计"},{"ENABLE_DIAGNOSTIC","诊断上报"},{"ENABLE_APPSTORE_FILING","应用商店备案上报"},
            {"ENABLE_FRAUD","反诈相关域名"},{"ENABLE_TELESAFE","腾讯安全相关域名"},{"ENABLE_360","360 相关域名"},
            {"ENABLE_UID_CLOUD","阻断云服务联网（影响云同步）"},{"ENABLE_UID_LOGSYSTEM","阻断日志应用联网"},
            {"FORCE_WITH_PROXY","同时处理经过代理的流量"},{"DISABLE_IQOO_FRAUD","停用 i管家反诈服务"},
            {"DISABLE_PHONE_FRAUD","停用安全中心反诈服务"},{"DISABLE_WORD_DETECT","停用关键词检测服务"}
        }:new String[][]{{"DISABLE_SCAN","停用自动扫描"},{"DISABLE_SCAN_UI","停用扫描页面"},{"DISABLE_PUSH","停用 i管家推送"}};
        ScrollView scroll=new ScrollView(this);LinearLayout list=new LinearLayout(this);list.setOrientation(LinearLayout.VERTICAL);list.setPadding(dp(18),dp(6),dp(18),dp(8));scroll.addView(list);
        list.addView(text("选项自动保存，随总开关一起生效。",13,muted,false));
        for(String[] item:items){
            CheckBox box=new CheckBox(this);box.setText(item[1]);box.setTextColor(ink);box.setTextSize(14);box.setMinHeight(dp(48));box.setChecked(state.enabled(item[0]));
            box.setOnCheckedChangeListener((b,value)->{if(!rendering)change(item[0],value);});optionSwitches.put(item[0],box);list.addView(box,new LinearLayout.LayoutParams(-1,-2));
        }
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle(privacy?"隐私选项":"扫描选项").setView(scroll).setPositiveButton("完成",null).create();
        dialog.setOnDismissListener(d->optionSwitches.clear());dialog.show();
    }
    private void showMenu(){
        PopupMenu popup=new PopupMenu(this,menuButton);Menu menu=popup.getMenu();
        menu.add(0,1,0,"刷新状态");menu.add(0,2,1,"运行详情");
        if(connected&&state!=null&&state.active()){
            menu.add(0,3,2,"修复");menu.add(0,4,3,"停用工具箱");
            if("complete".equals(state.status.get("MIGRATION"))||"pending".equals(state.status.get("MIGRATION")))menu.add(0,5,4,"退回旧模块");
        }
        menu.add(0,6,5,"操作记录");menu.add(0,7,6,"关于");
        popup.setOnMenuItemClickListener(item->{
            switch(item.getItemId()){
                case 1:if(connected)refresh();else connect();break;
                case 2:showDetails();break;
                case 3:repair();break;
                case 4:confirm("停用工具箱","恢复所管理的设置并停止自动维护。准备卸载时请先做这一步。",()->operate("正在恢复…",()->root.action("deactivate")));break;
                case 5:confirm("退回旧模块","工具箱会先恢复自身改动，再把备份中的旧模块按原设置放回并启动。",()->operate("正在恢复旧模块…",()->root.action("rollback")));break;
                case 6:showLog();break;
                case 7:String version="";try{version=getPackageManager().getPackageInfo(getPackageName(),0).versionName;}catch(Exception ignored){}showText("守卫工具箱 "+version,"三个开关分别控制隐私守卫、更新暂停和扫描守卫。\n\n切换后自动保存并应用；重新进入会读取实际状态。\n\n卸载前，可在管理菜单中选择「停用工具箱」。");break;
            }return true;
        });popup.show();
    }
    private void showDetails(){
        StringBuilder details=new StringBuilder();
        if(state!=null){
            details.append("实际检查：").append("ok".equals(state.status.get("CHECK"))?"通过":"尚未通过或未启用");
            details.append("\n定时维护：").append(state.needsDaemon()?
                ("running".equals(state.status.get("DAEMON"))?"运行中":"已停止，需修复"):"无需常驻");
            if("updates".equals(state.status.get("MAINTENANCE")))details.append("（仅更新设置）");
            details.append("\n开机恢复：").append("installed".equals(state.status.get("BOOT"))?"已设置":"未设置或需修复");
            details.append("\n最近完整应用：").append(state.status.getOrDefault("LAST_TIME",""));
            if(lastOperationMs>0)details.append("\n本次操作耗时：").append(String.format(Locale.ROOT,"%.1f 秒",lastOperationMs/1000.0));
            for(String key:new String[]{"FIREWALL","COMPONENTS","SETTINGS"})if("drift".equals(state.status.get(key)))details.append("\n存在差异：").append(key.equals("FIREWALL")?"网络规则":key.equals("COMPONENTS")?"组件":"更新设置");
        }else details.append("尚未读取到运行状态。");
        if(!lastError.isEmpty())details.append("\n\n最近一次未完成的操作：\n").append(lastError);showText("运行详情",details.toString());
    }
    private void showLog(){
        if(!connected){showText("操作记录","请先连接 root 权限。");return;}
        busy=true;updateEnabled();
        WORK.execute(()->{
            String result;try{result=root.action("log");}catch(Exception e){result=errorText(e);}final String output=result;
            runOnUiThread(()->{if(isDestroyed())return;busy=false;render();showText("操作记录",output.trim().isEmpty()?"暂无记录":output);});
        });
    }
    private void showText(String title,String message){
        ScrollView scroll=new ScrollView(this);TextView view=text(message,14,ink,false);view.setTextIsSelectable(true);view.setPadding(dp(22),dp(10),dp(22),dp(14));scroll.addView(view);
        new AlertDialog.Builder(this).setTitle(title).setView(scroll).setPositiveButton("关闭",null).show();
    }
    private void confirm(String title,String message,Runnable action){new AlertDialog.Builder(this).setTitle(title).setMessage(message).setNegativeButton("取消",null).setPositiveButton("确认",(d,w)->action.run()).show();}
    @Override protected void onResume(){super.onResume();if(connected&&!busy&&SystemClock.elapsedRealtime()-lastRefresh>1500)refresh();}
}
