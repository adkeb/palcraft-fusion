package dev.rehan.passthrough.client.mixin;

import dev.rehan.passthrough.client.SurvivalRealmButtons;
import dev.rehan.passthrough.client.ExchangeScreen;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.gui.screens.inventory.CraftingScreen;
import net.minecraft.client.gui.screens.inventory.InventoryScreen;
import net.minecraft.network.chat.Component;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin({CraftingScreen.class, InventoryScreen.class})
abstract class SurvivalRealmScreenMixin extends Screen {
    protected SurvivalRealmScreenMixin(Component title) { super(title); }
    @Inject(method="init", at=@At("RETURN"))
    private void palcraft$realmButton(CallbackInfo ci) {
        var exchange = ExchangeScreen.inventoryButton(this);
        if (exchange != null) addRenderableWidget(exchange);
        var button = SurvivalRealmButtons.create(this);
        if (button != null) addRenderableWidget(button);
    }
}
