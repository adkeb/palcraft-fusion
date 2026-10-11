package dev.rehan.passthrough.client;

import com.google.gson.JsonObject;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.gui.screens.inventory.CraftingScreen;
import net.minecraft.client.gui.screens.inventory.InventoryScreen;
import net.minecraft.network.chat.Component;

/** Normal crafting and inventory screens keep their vanilla slots and recipes. */
public final class SurvivalRealmButtons {
    public static Button create(Screen screen) {
        Minecraft mc = Minecraft.getInstance();
        if (!ClientBridge.survivalRealmEnabled || !ClientBridge.worldInteractionsReady() || mc.player == null || mc.level == null)
            return null;
        boolean enter = screen instanceof CraftingScreen && mc.level.dimension() == net.minecraft.world.level.Level.OVERWORLD
            && !ClientBridge.survivalRealmActive;
        boolean leave = screen instanceof InventoryScreen && ClientBridge.survivalRealmActive;
        if (!enter && !leave) return null;
        Button button = Button.builder(Component.literal(enter ? "进入资源世界" : "返回帕鲁世界"), clicked -> {
            clicked.active = false;
            JsonObject scope = ClientBridge.trustedWorldView();
            if (scope == null) { clicked.active = true; return; }
            JsonObject view = scope.getAsJsonObject("world_view"), query = new JsonObject();
            query.addProperty("t", enter ? "survival_enter" : "survival_return");
            for (String key : new String[]{"world_session", "dim", "view"}) query.add(key, view.get(key));
            query.addProperty("container_id", mc.player.containerMenu.containerId);
            ClientBridge.request(query, result -> mc.execute(() -> {
                if (result.has("ok") && result.get("ok").getAsBoolean()) {
                    ClientBridge.survivalRealmActive = result.get("active").getAsBoolean();
                    mc.gui.setScreen(null);
                } else {
                    clicked.active = true;
                    if (mc.player != null && result.has("error")) mc.gui.hud.getChat().addClientSystemMessage(Component.literal(result.get("error").getAsString()));
                }
            }));
        }).bounds(screen.width / 2 + (leave ? 6 : -66), screen.height - 26, 132, 20).build();
        return button;
    }
    private SurvivalRealmButtons() {}
}
