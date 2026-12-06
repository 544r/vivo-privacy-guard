package cn.local.vivoguard;

import java.util.LinkedHashMap;
import java.util.Map;

public final class GuardStateTest {
    private static void check(boolean condition,String message){if(!condition)throw new AssertionError(message);}
    private static Map<String,String> status(){
        Map<String,String> values=new LinkedHashMap<>();
        for(String key:GuardState.KEYS)values.put(key,"1");
        values.put("UPDATE_PAUSE","0");values.put("ACTIVE","1");values.put("CHECK","ok");
        values.put("DAEMON","running");values.put("BOOT","installed");return values;
    }
    public static void main(String[] args){
        Map<String,String> initial=status();GuardState current=GuardState.read(initial);
        Map<String,Boolean> request=current.change("MASTER_ENABLE",false);
        check(request.size()==21,"hidden settings must not be dropped");
        check(!request.get("UPDATE_PAUSE"),"editing privacy must preserve update pause OFF");
        check(request.get("DISABLE_SCAN_UI")&&request.get("DISABLE_PUSH"),"hidden scanner choices must be kept");
        check(current.enabled("MASTER_ENABLE"),"unconfirmed change must not mutate readback");
        request.put("UPDATE_PAUSE",true);
        check(!current.enabled("UPDATE_PAUSE"),"caller must not mutate stored settings");
        check(GuardState.read(initial).enabled("MASTER_ENABLE"),"failed edit must render old readback");
        Map<String,String> partial=status();partial.put("MASTER_ENABLE","0");partial.put("CHECK","drift");
        GuardState failed=GuardState.read(partial);
        check(!failed.enabled("MASTER_ENABLE")&&!failed.healthy(),"partial apply must not appear successful");
        partial.put("CHECK","ok");partial.put("DAEMON","stopped");
        check(!GuardState.read(partial).healthy(),"legacy dead daemon must not look healthy");
        partial.put("MAINTENANCE","on-demand");
        check(GuardState.read(partial).healthy(),"update OFF must not require a resident daemon");
        partial.put("UPDATE_PAUSE","1");partial.put("MAINTENANCE","updates");
        check(!GuardState.read(partial).healthy(),"update ON still requires its maintenance daemon");
        partial.put("DAEMON","running");
        check(GuardState.read(partial).healthy(),"running updater rejected");
        partial.put("BOOT","absent");
        check(!GuardState.read(partial).healthy(),"on-demand still needs boot restoration");
        Map<String,String> missing=status();missing.remove("DISABLE_SCAN_UI");
        try{GuardState.read(missing);throw new AssertionError("missing hidden setting accepted");}catch(IllegalArgumentException expected){}
        Map<String,String> invalid=status();invalid.put("ENABLE_360","2");
        try{GuardState.read(invalid);throw new AssertionError("invalid setting accepted");}catch(IllegalArgumentException expected){}
        check(current.healthy(),"valid state rejected");
        System.out.println("PASS preserve hidden settings, update OFF, immutable requests, failed apply readback, incomplete status rejection");
    }
}
