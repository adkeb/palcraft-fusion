package dev.rehan.passthrough.mixin;

import dev.rehan.passthrough.PalEntityBridge;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.LivingEntity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

@Mixin(LivingEntity.class)
abstract class PalCombatEffectMixin {
    @Inject(method="addEffect(Lnet/minecraft/world/effect/MobEffectInstance;Lnet/minecraft/world/entity/Entity;)Z",at=@At("HEAD"),cancellable=true)
    private void palcraft$ownedCombatEffect(MobEffectInstance effect,Entity source,CallbackInfoReturnable<Boolean> cir){
        LivingEntity self=(LivingEntity)(Object)this;
        if(!self.level().isClientSide()&&PalEntityBridge.captureCombatEffect(self,effect,source))
            cir.setReturnValue(false); // Native receipt pending; no second MC effect/tick and no fake native success.
    }
}
