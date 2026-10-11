package dev.rehan.passthrough.mixin;

import dev.rehan.passthrough.PalEntityBridge;
import net.minecraft.world.entity.Entity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Unique;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin(Entity.class)
abstract class PalCombatIgnitionMixin {
    @Unique private int palcraft$previousFire;
    @Inject(method="setRemainingFireTicks(I)V",at=@At("HEAD"))
    private void palcraft$beforeIgnition(int ticks,CallbackInfo ci){palcraft$previousFire=((Entity)(Object)this).getRemainingFireTicks();}
    @Inject(method="setRemainingFireTicks(I)V",at=@At("TAIL"))
    private void palcraft$afterIgnition(int ticks,CallbackInfo ci){
        Entity self=(Entity)(Object)this;
        if(!self.level().isClientSide())PalEntityBridge.captureCombatIgnition(self,palcraft$previousFire);
    }
}
