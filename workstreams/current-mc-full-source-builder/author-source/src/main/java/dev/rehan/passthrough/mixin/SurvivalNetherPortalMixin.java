package dev.rehan.passthrough.mixin;

import dev.rehan.passthrough.SurvivalRealm;
import net.minecraft.core.BlockPos;
import net.minecraft.resources.ResourceKey;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.NetherPortalBlock;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

@Mixin(NetherPortalBlock.class)
abstract class SurvivalNetherPortalMixin {
    @Redirect(method="getPortalDestination", at=@At(value="FIELD", target="Lnet/minecraft/world/level/Level;OVERWORLD:Lnet/minecraft/resources/ResourceKey;"))
    private ResourceKey<Level> palcraft$resourceReturn(ServerLevel source, Entity entity, BlockPos portal) {
        return entity instanceof ServerPlayer player ? SurvivalRealm.netherReturn(player) : Level.OVERWORLD;
    }
}
