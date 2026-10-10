package dev.rehan.passthrough.mixin;

import dev.rehan.passthrough.SurvivalRealm;
import net.minecraft.server.MinecraftServer;
import net.minecraft.world.level.levelgen.WorldGenSettings;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Mutable;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.ModifyArgs;
import org.spongepowered.asm.mixin.injection.invoke.arg.Args;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin(MinecraftServer.class)
abstract class SurvivalServerMixin {
    @Mutable @Shadow @Final private WorldGenSettings worldGenSettings;
    @Inject(method="<init>", at=@At("RETURN"))
    private void palcraft$normalGeneration(CallbackInfo ci) {
        worldGenSettings = SurvivalRealm.upgrade((MinecraftServer)(Object)this, worldGenSettings);
    }
    @ModifyArgs(method="createLevels", at=@At(value="INVOKE", target="Lnet/minecraft/server/level/ServerLevel;<init>(Lnet/minecraft/server/MinecraftServer;Ljava/util/concurrent/Executor;Lnet/minecraft/world/level/storage/LevelStorageSource$LevelStorageAccess;Lnet/minecraft/world/level/storage/ServerLevelData;Lnet/minecraft/resources/ResourceKey;Lnet/minecraft/world/level/dimension/LevelStem;ZJLjava/util/List;Z)V"))
    private void palcraft$normalSpawners(Args args) {
        if (SurvivalRealm.enabled() && args.get(4) == SurvivalRealm.LEVEL) args.set(8, SurvivalRealm.spawners());
    }
}
