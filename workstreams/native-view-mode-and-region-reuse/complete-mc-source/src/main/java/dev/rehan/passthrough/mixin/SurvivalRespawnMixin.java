package dev.rehan.passthrough.mixin;

import dev.rehan.passthrough.SurvivalRealm;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.portal.TeleportTransition;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

@Mixin(ServerPlayer.class)
abstract class SurvivalRespawnMixin {
    @Inject(method="findRespawnPositionAndUseSpawnBlock", at={@At(value="RETURN",ordinal=1),@At(value="RETURN",ordinal=2)}, cancellable=true)
    private void palcraft$resourceFallback(boolean alive, TeleportTransition.PostTeleportTransition post,
                                           CallbackInfoReturnable<TeleportTransition> cir) {
        cir.setReturnValue(SurvivalRealm.fallbackSpawn((ServerPlayer)(Object)this, cir.getReturnValue()));
    }
}
