package dev.rehan.passthrough;

import com.google.gson.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import net.minecraft.core.component.DataComponents;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.projectile.Projectile;
import net.minecraft.world.entity.projectile.arrow.Arrow;
import net.minecraft.world.damagesource.DamageSource;
import net.minecraft.world.item.alchemy.PotionContents;

/** Vanilla server contact provenance. Native Pal owns the effects on its health avatars. */
final class PalCombatEffects {
    private record Contact(LivingEntity target,long gameTime,JsonObject hit) {}
    private record Fire(LivingEntity target,long until,JsonObject contact) {}
    private record FireCandidate(LivingEntity target,long until,JsonObject contact) {}
    private static final Map<UUID,Contact> contacts=new LinkedHashMap<>();
    private static final Map<UUID,Fire> fires=new LinkedHashMap<>();
    private static final Map<UUID,FireCandidate> fireCandidates=new LinkedHashMap<>();
    private PalCombatEffects() {}
    static void reset(){contacts.clear();fires.clear();fireCandidates.clear();}
    static void capture(JsonObject hit,DamageSource damage,LivingEntity target){
        JsonArray effects=new JsonArray();int fire=0;
        if(damage.getDirectEntity() instanceof Arrow arrow){
            var stack=arrow.getPickupItemStackOrigin();
            PotionContents potion=stack.getOrDefault(DataComponents.POTION_CONTENTS,PotionContents.EMPTY);
            float scale=stack.getOrDefault(DataComponents.POTION_DURATION_SCALE,1.0F);
            if(!Float.isFinite(scale)||scale<0)throw new IllegalArgumentException("Invalid actual arrow potion scale");
            potion.forEachEffect(effect->{if(effects.size()>=64)throw new IllegalArgumentException("Complete effect payload exceeds bound");effects.add(row(effect));},scale);
        }
        if(damage.getDirectEntity() instanceof Projectile projectile && projectile.isOnFire())
            fire=Math.max(0,target.getRemainingFireTicks()); // Vanilla already ignited this actual target.
        hit.add("effects",effects);hit.addProperty("fire_ticks",fire);
        hit.addProperty("effect_origin","vanilla_server_contact");
    }
    private static JsonObject row(MobEffectInstance effect){
        JsonObject r=new JsonObject();
        r.addProperty("id",effect.getEffect().unwrapKey().map(k->k.identifier().toString()).orElseThrow());
        r.addProperty("duration_ticks",effect.getDuration());r.addProperty("amplifier",effect.getAmplifier());
        r.addProperty("ambient",effect.isAmbient());r.addProperty("particles",effect.isVisible());r.addProperty("icon",effect.showIcon());
        return r;
    }
    static void remember(JsonObject event,LivingEntity target){
        if(event.has("effect_only"))return;
        contacts.put(target.getUUID(),new Contact(target,target.level().getGameTime(),event.deepCopy()));
        trim(contacts);
        int fire=event.get("fire_ticks").getAsInt();if(fire>0)awaitFire(event,target,fire);
    }
    private static <T> void trim(Map<UUID,T> map){while(map.size()>2048)map.remove(map.keySet().iterator().next());}
    private static Contact contact(LivingEntity target){
        Contact c=contacts.get(target.getUUID());
        if(c==null||c.target()!=target||c.target().level()!=target.level()||c.gameTime()!=target.level().getGameTime())return null;
        return c;
    }
    private static boolean sourceMatches(Contact c,Entity source){
        if(source==null||source.level()!=c.target().level()||MobWar.isProxy(source))return false;
        String from="mc:"+source.getUUID();
        if(from.equals(c.hit().get("source").getAsString()))return true;
        return source instanceof Projectile && c.hit().has("direct_entity") && from.equals(c.hit().get("direct_entity").getAsString());
    }
    /** HEAD of the actual vanilla addEffect, after that attack's real hurt callback. */
    public static boolean effect(LivingEntity target,MobEffectInstance effect,Entity source){
        if(!PalEntityBridge.nativeEffectTarget(target))return false;
        Contact c=contact(target);if(c==null||!sourceMatches(c,source))return false;
        JsonObject value=row(effect);
        for(JsonElement old:c.hit().getAsJsonArray("effects"))if(old.equals(value))return true;
        JsonArray actual=new JsonArray();actual.add(value);
        String tag="effect:"+value;
        return publish(c,actual,0,tag);
    }
    /** TAIL of vanilla ignition. Decreasing fire counters never create another contact. */
    public static void ignition(Entity entity,int before){
        if(!(entity instanceof LivingEntity target)||!PalEntityBridge.nativeEffectTarget(target))return;
        int actual=target.getRemainingFireTicks();if(actual<=0||actual<=before)return;
        Contact c=contact(target);if(c==null)return;
        if(c.hit().get("fire_ticks").getAsInt()>=actual)return;
        publish(c,new JsonArray(),actual,"fire:"+actual);
    }
    private static boolean publish(Contact c,JsonArray effects,int fire,String tag){
        JsonObject child=c.hit().deepCopy();String parent=child.get("id").getAsString();
        child.addProperty("id",UUID.nameUUIDFromBytes(("palcraft:effect-contact\n"+parent+"\n"+tag).getBytes(StandardCharsets.UTF_8)).toString());
        child.addProperty("parent_hit",parent);child.addProperty("effect_only",true);child.addProperty("amount",0);
        child.add("effects",effects);child.addProperty("fire_ticks",fire);child.addProperty("effect_origin","vanilla_server_post_hit");
        // Same source/target/dimension/epochs/player binding and direct contact.
        // This child never replays the parent's native damage call.
        boolean persisted=PalEntityBridge.persistEffectContact(child,c.target());
        if(persisted&&fire>0)awaitFire(child,c.target(),fire);
        return persisted;
    }
    private static void awaitFire(JsonObject contact,LivingEntity target,int ticks){
        fireCandidates.put(UUID.fromString(contact.get("id").getAsString()),
                new FireCandidate(target,target.level().getGameTime()+ticks,contact.deepCopy()));trim(fireCandidates);
    }
    private static boolean text(JsonObject object,String key,String value){
        return object.has(key)&&object.get(key).isJsonPrimitive()&&value.equals(object.get(key).getAsString());
    }
    /** Only the existing real native-result poll grants a bounded delegation. */
    static void result(String id,JsonObject result){
        FireCandidate candidate=fireCandidates.remove(UUID.fromString(id));if(candidate==null)return;
        LivingEntity target=candidate.target();JsonObject q=candidate.contact();
        if(!PalEntityBridge.combatReceiptScope(q)||!Objects.equals(PalEntityBridge.nativeEffectTargetId(target),q.get("target").getAsString()))return;
        for(String key:List.of("id","session","source_epoch","target_epoch","source","target","dimension","mc_epoch"))
            if(!text(result,key,q.get(key).getAsString()))return;
        if(!text(result,"epoch",q.get("target_epoch").getAsString())||!result.has("native_effects")||!result.get("native_effects").isJsonObject())return;
        JsonObject nativeEffects=result.getAsJsonObject("native_effects");
        if(!nativeEffects.has("receipts")||!nativeEffects.get("receipts").isJsonArray())return;
        for(JsonElement entry:nativeEffects.getAsJsonArray("receipts")){
            if(!entry.isJsonObject())continue;JsonObject row=entry.getAsJsonObject();
            if(!text(row,"native_status","Burn")||!row.has("native_status_id")||row.get("native_status_id").getAsInt()!=19
                    ||!row.has("native_state_observed")||!row.get("native_state_observed").getAsBoolean()
                    ||!row.has("native_remaining"))continue;
            double remaining=row.get("native_remaining").getAsDouble();
            long available=candidate.until()-target.level().getGameTime();
            if(!Double.isFinite(remaining)||remaining<=0||available<=0)return;
            // Native GetRemainingTime is its actual remaining seconds. The MC
            // lease cannot outlast this receipt or the original vanilla ignition.
            long span=(long)Math.floor(Math.min(available,remaining*20.0));if(span<=0)return;
            fires.put(target.getUUID(),new Fire(target,target.level().getGameTime()+span,q));trim(fires);return;
        }
    }
    static boolean nativeFireOwnsTick(LivingEntity target){
        Fire f=fires.get(target.getUUID());
        if(f==null)return false;
        if(f.target()!=target||!PalEntityBridge.combatReceiptScope(f.contact())
                ||!Objects.equals(PalEntityBridge.nativeEffectTargetId(target),f.contact().get("target").getAsString())
                ||target.getRemainingFireTicks()<=0||target.level().getGameTime()>=f.until()){
            fires.remove(target.getUUID());return false;
        }
        return true;
    }
}
